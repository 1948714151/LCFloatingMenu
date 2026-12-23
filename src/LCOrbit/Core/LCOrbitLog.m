#import "LCOrbitLog.h"
#import "LCOrbitStorage.h"
#import "LCOrbitHost.h"
#import <objc/message.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <stdlib.h>
#import <time.h>

@interface LCOrbitStorage (LogDirectory)
+ (nullable NSString *)rootPath;
@end

static const NSUInteger LogLimit=262144;
static BOOL Kind(NSString *kind) { return [kind isEqual:@"runtime"] || [kind isEqual:@"tweaks"]; }
static BOOL Regular(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation,&info)==0 && S_ISREG(info.st_mode);
}
static NSData *Encode(NSArray *events) {
    return [NSJSONSerialization dataWithJSONObject:@{@"schemaVersion":@1,@"events":events}
        options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
}
static NSArray *ReadEvents(NSString *path) {
    if(!Regular(path) || [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize]>LogLimit) return nil;
    NSData *bytes=[NSData dataWithContentsOfFile:path];
    NSDictionary *document=bytes?[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil]:nil;
    if(![document isKindOfClass:NSDictionary.class] || ![document[@"schemaVersion"] isEqual:@1] ||
       ![document[@"events"] isKindOfClass:NSArray.class]) return nil;
    for(id event in document[@"events"])
        if(![event isKindOfClass:NSDictionary.class] || ![event[@"event"] isKindOfClass:NSString.class]) return nil;
    return document[@"events"];
}
static NSString *OldPath(NSString *path) {
    return [path.stringByDeletingPathExtension stringByAppendingString:@".old.json"];
}
static NSDictionary *Event(NSString *event,id details) {
    // v1.3.18.32: one shared formatter for every record — building an ICU-backed
    // date formatter per event cost more than formatting the date. Callers hold
    // the class lock; the accessor is guarded anyway.
    static NSISO8601DateFormatter *format;static dispatch_once_t once;
    static time_t cachedSecond;static NSString *cachedStamp;
    dispatch_once(&once, ^{ format=[NSISO8601DateFormatter new]; });
    NSString *stamp;
    // v1.3.18.34: the formatter has whole-second resolution. A burst of log
    // events (the normal case for lifecycle/gesture traces) shares one stored
    // string instead of going through ICU once per record.
    @synchronized(format) {
        time_t second=time(NULL);
        if(!cachedStamp || second!=cachedSecond) {
            NSString *fresh=[format stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)second]];
            if(fresh) { cachedStamp=fresh;cachedSecond=second; }
        }
        stamp=cachedStamp?:@"";
    }
    NSString *guest=[LCOrbitHost guestIdentifier]?:@"unknown";
    NSMutableDictionary *record=[@{@"timestamp":stamp,
        @"guestID":guest,@"context":[LCOrbitHost isHostUI]?@"lc-host":@"guest",
        @"pid":@(getpid()),@"event":[event isKindOfClass:NSString.class]?event:@"unknown"} mutableCopy];
    if(details) record[@"details"]=details;
    if(![NSJSONSerialization isValidJSONObject:record]) record[@"details"]=[details description]?:@"";
    // Probe the encoded size only when the record could actually be oversized: a
    // details blob of 8192 characters or less cannot encode past half the limit,
    // and almost every record is small.
    NSString *text=[details description];
    if(text.length>8192) {
        NSData *encoded=Encode(@[record]);
        if(encoded.length>LogLimit/2) {
            record[@"details"]=[text substringToIndex:MIN(text.length,8192)];
            record[@"truncated"]=@YES;
            record[@"event"]=[record[@"event"] substringToIndex:MIN([record[@"event"] length],256)];
            record[@"guestID"]=[guest substringToIndex:MIN(guest.length,512)];
        }
    }
    return record;
}
static BOOL EnsureDirectory(NSString *directory) {
    NSFileManager *fm=NSFileManager.defaultManager;
    if(![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    struct stat info;
    return lstat(directory.fileSystemRepresentation,&info)==0 && S_ISDIR(info.st_mode);
}
static int Lock(NSString *path) {
    // Validate the parent root before creating logs beneath it. Checking only
    // the final logs directory would follow a replaced/symlinked LCOrbit root.
    NSString *root=[LCOrbitStorage rootPath];
    if(!root.length || !EnsureDirectory(root)) return -1;
    if(!EnsureDirectory(path.stringByDeletingLastPathComponent)) return -1;
    NSString *lock=[path stringByAppendingString:@".lock"];
    int descriptor=open(lock.fileSystemRepresentation,O_CREAT|O_RDWR|O_NOFOLLOW,0600);
    if(descriptor<0) return -1;
    if(flock(descriptor,LOCK_EX)!=0) {close(descriptor);return -1;}
    return descriptor;
}
static void Unlock(int descriptor) { flock(descriptor,LOCK_UN);close(descriptor); }
static NSString *LegacyRoot(void) {
    NSString *group=[LCOrbitHost appGroupPath];
    if(group.length) return [group stringByAppendingPathComponent:@"LiveContainer/LCFloatingMenu"];
    const char *home=getenv("LC_HOME_PATH");
    return home && home[0]?[[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"Documents/LCFloatingMenu"]:nil;
}
static BOOL WriteImportedEvents(NSArray *events,NSString *path) {
    NSMutableArray *current=[NSMutableArray array];
    NSData *previous=nil;
    for(NSDictionary *event in events) {
        [current addObject:event];
        NSData *bytes=Encode(current);
        if(bytes.length>LogLimit) {
            [current removeLastObject];previous=Encode(current);
            [current removeAllObjects];[current addObject:event];
        }
    }
    if(previous && ![previous writeToFile:OldPath(path) atomically:YES]) return NO;
    return [Encode(current) writeToFile:path atomically:YES];
}
// A separate marker survives rotation and clear, so old plaintext history is
// never resurrected after the user clears the JSON log.
static void ImportLegacy(NSString *path,NSString *kind) {
    NSString *marker=[path stringByAppendingString:@".migrated"];
    NSFileManager *fm=NSFileManager.defaultManager;
    if([fm fileExistsAtPath:marker]) return;
    if(Regular(path)) {
        [NSData.data writeToFile:marker atomically:YES];
        return;
    }
    NSString *legacy=[LegacyRoot() stringByAppendingPathComponent:[kind isEqual:@"runtime"]?@"diagnostics.log":@"tweaks.log"];
    NSMutableArray *events=[NSMutableArray array];
    if(legacy) for(NSString *file in @[[legacy stringByAppendingString:@".old"],legacy]) {
        if(!Regular(file)) continue;
        // Read a bounded tail from old logs without loading unbounded user files.
        NSFileHandle *handle=[NSFileHandle fileHandleForReadingAtPath:file];
        unsigned long long length=[handle seekToEndOfFile];
        [handle seekToFileOffset:length>LogLimit?length-LogLimit:0];
        NSData *tail=[handle readDataOfLength:LogLimit];[handle closeFile];
        NSString *text=nil;
        for(NSUInteger skip=0;!text && skip<MIN((NSUInteger)4,tail.length);skip++)
            text=[[NSString alloc] initWithData:[tail subdataWithRange:NSMakeRange(skip,tail.length-skip)] encoding:NSUTF8StringEncoding];
        for(NSUInteger offset=0;offset<text.length;) {
            NSRange range=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(offset,MIN((NSUInteger)16384,text.length-offset))];
            [events addObject:Event(@"legacy-import",@{@"source":file.lastPathComponent,@"text":[text substringWithRange:range]})];
            offset=NSMaxRange(range);
        }
    }
    if(WriteImportedEvents(events,path)) [NSData.data writeToFile:marker atomically:YES];
}
static NSMutableArray *CurrentEvents(NSString *path) {
    NSArray *events=ReadEvents(path);
    if(events) return [events mutableCopy];
    if(Regular(path)) {
        NSString *corrupt=[path.stringByDeletingPathExtension stringByAppendingString:@".corrupt.json"];
        [NSFileManager.defaultManager removeItemAtPath:corrupt error:nil];
        [NSFileManager.defaultManager moveItemAtPath:path toPath:corrupt error:nil];
        return [NSMutableArray arrayWithObject:Event(@"log-recovered",@"Invalid JSON log preserved as .corrupt.json")];
    }
    return [NSMutableArray array];
}

// v1.3.18.32: events wait in a small per-kind buffer and reach the disk in one
// read-modify-write per batch instead of one per event. A burst of audio or
// lifecycle events used to re-read, re-parse, re-encode and re-write the whole
// file for every single event. Records are stamped when the event happens, not
// when the batch lands, so contents are unchanged. The buffer also empties on
// every read, on clear and at process exit, so tests and exports see each event
// immediately; only a crash can lose the last third of a second's records.
static const NSUInteger FlushCount=16;
static const int64_t FlushDelay=(int64_t)(.3*NSEC_PER_SEC);
static NSMutableDictionary<NSString *,NSMutableArray *> *Pending(void) {
    static NSMutableDictionary *pending;
    if(!pending) pending=[NSMutableDictionary dictionary];
    return pending;
}
static BOOL FlushScheduled=NO;
// The batch walk is exactly the old per-event append (read, merge, rotate) with
// the records already built, so the on-disk result matches appending them one by
// one; only the intermediate files are skipped. Batches that fit take the fast
// path: one encode and one write for the lot.
static void WriteRecords(NSString *kind,NSArray *records) {
    NSString *path=[LCOrbitLog pathForKind:kind];
    if(!path || !records.count) return;
    int descriptor=Lock(path);if(descriptor<0) return;
    @try {
        ImportLegacy(path,kind);
        NSMutableArray *base=CurrentEvents(path);
        NSMutableArray *events=[base mutableCopy];
        [events addObjectsFromArray:records];
        NSData *bytes=Encode(events);
        if(bytes.length>LogLimit) {
            events=[base mutableCopy];
            for(NSDictionary *record in records) {
                [events addObject:record];
                bytes=Encode(events);
                if(bytes.length>LogLimit) {
                    NSArray *previous=[events subarrayWithRange:NSMakeRange(0,events.count-1)];
                    NSData *old=Encode(previous);
                    if(old.length<=LogLimit && ![old writeToFile:OldPath(path) atomically:YES]) return;
                    events=[NSMutableArray arrayWithObject:events.lastObject];
                    bytes=Encode(events);
                }
            }
        }
        if(bytes.length<=LogLimit) [bytes writeToFile:path atomically:YES];
    } @finally { Unlock(descriptor); }
}
static void FlushKind(NSString *kind) {
    NSMutableArray *buffer=Pending()[kind];
    if(!buffer.count) return;
    NSArray *records=[buffer copy];
    [buffer removeAllObjects];
    WriteRecords(kind,records);
}
static void FlushAll(void) { FlushKind(@"runtime"); FlushKind(@"tweaks"); }
static void FlushAtExit(void) {
    // Workers and tests append and leave; without this their last batch would
    // never land. exit() runs handlers after main returns.
    @autoreleasepool { @try { @synchronized([LCOrbitLog class]) { FlushAll(); } }
        @catch(NSException *exception) { } }
}

@implementation LCOrbitLog
+ (NSString *)pathForKind:(NSString *)kind {
    if(!Kind(kind)) return nil;
    NSString *root=[LCOrbitStorage rootPath];
    return root.length?[[root stringByAppendingPathComponent:@"logs"] stringByAppendingPathComponent:[kind stringByAppendingString:@".json"]]:nil;
}
+ (void)appendEvent:(NSString *)event details:(id)details kind:(NSString *)kind {
    @try { @synchronized(self) {
        if(![self pathForKind:kind]) return;
        NSMutableArray *buffer=Pending()[kind];
        if(!buffer) buffer=Pending()[kind]=[NSMutableArray array];
        [buffer addObject:Event(event,details)];
        static dispatch_once_t exitOnce;
        dispatch_once(&exitOnce, ^{ atexit(FlushAtExit); });
        if(buffer.count>=FlushCount) {
            FlushKind(kind);
        } else if(!FlushScheduled) {
            FlushScheduled=YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,FlushDelay),
                dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
                @try { @synchronized([LCOrbitLog class]) {
                    FlushScheduled=NO;
                    FlushAll();
                } } @catch(NSException *exception) { /* Logging must never break the guest. */ }
            });
        }
    } } @catch(NSException *exception) { /* Logging must never break the guest. */ }
}
+ (NSData *)dataForKind:(NSString *)kind {
    @try { @synchronized(self) {
        NSString *path=[self pathForKind:kind];if(!path) return Encode(@[]);
        FlushKind(kind);   // buffered records must be visible to the very next read
        int descriptor=Lock(path);if(descriptor<0) return Encode(@[]);
        @try {
            ImportLegacy(path,kind);
            NSMutableArray *events=[NSMutableArray arrayWithArray:ReadEvents(OldPath(path))?:@[]];
            [events addObjectsFromArray:ReadEvents(path)?:@[]];
            if([kind isEqualToString:@"runtime"] && [LCOrbitHost isHostUI]) {
                [events sortUsingComparator:^NSComparisonResult(NSDictionary *left,NSDictionary *right) {
                    NSString *a=left[@"timestamp"]?:@"";
                    NSString *b=right[@"timestamp"]?:@"";
                    return [a compare:b];
                }];
            }
            return Encode(events)?:Encode(@[]);
        } @finally { Unlock(descriptor); }
    } } @catch(NSException *exception) { return Encode(@[]); }
}
+ (void)clearKind:(NSString *)kind {
    @try { @synchronized(self) {
        NSString *path=[self pathForKind:kind];if(!path) return;
        // Clearing removes history, so records still waiting in the buffer go too.
        [Pending()[kind] removeAllObjects];
        int descriptor=Lock(path);if(descriptor<0) return;
        @try {
            if([Encode(@[]) writeToFile:path atomically:YES]) {
                [NSData.data writeToFile:[path stringByAppendingString:@".migrated"] atomically:YES];
                [NSFileManager.defaultManager removeItemAtPath:OldPath(path) error:nil];
                [NSFileManager.defaultManager removeItemAtPath:[path.stringByDeletingPathExtension stringByAppendingString:@".corrupt.json"] error:nil];
            }
        } @finally { Unlock(descriptor); }
    } } @catch(NSException *exception) { }
}
@end
