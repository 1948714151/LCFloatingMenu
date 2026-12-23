#!/bin/sh
# macOS reference build. The maintained build is build/build-win.ps1 (Windows, LLVM/lld).
# Source list below mirrors build-win.ps1; keep both in sync when adding files.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT="${1:-$ROOT/dist/LCFloatingMenu.dylib}"
# Embed the source commit so Settings can show which commit a dylib came from.
BUILD_COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
case "$BUILD_COMMIT" in
    *[!0-9a-f]*|"") BUILD_COMMIT="unknown" ;;
esac
BUILD_COMMIT_FLAG="-DFM_BUILD_COMMIT=@\"$BUILD_COMMIT\""

mkdir -p "$(dirname "$OUT")"
xcrun clang "$BUILD_COMMIT_FLAG" -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 -fobjc-arc -Os \
    -dynamiclib -framework Foundation -framework UIKit -framework QuartzCore \
    -framework CoreGraphics -framework Security -framework AVFoundation \
    -install_name '@rpath/LCFloatingMenu.dylib' -Wl,-undefined,dynamic_lookup \
    "$ROOT/LCOrbit/Core/LCOrbitCore.m" \
    "$ROOT/LCOrbit/Core/LCOrbitHost.m" \
    "$ROOT/LCOrbit/Core/LCOrbitGuestService.m" \
    "$ROOT/LCOrbit/Core/LCOrbitMultitask.m" \
    "$ROOT/LCOrbit/Core/LCOrbitMultitaskUI.m" \
    "$ROOT/LCOrbit/Core/LCOrbitTaskSwitcher.m" \
    "$ROOT/LCOrbit/Core/LCOrbitHostSettings.m" \
    "$ROOT/LCOrbit/Core/LCOrbitOverlayManager.m" \
    "$ROOT/LCOrbit/Core/LCOrbitStorage.m" \
    "$ROOT/LCOrbit/Core/LCOrbitLog.m" \
    "$ROOT/LCOrbit/Core/LCOrbitKeepAlive.m" \
    "$ROOT/LCOrbit/Core/LCOrbitAudioGuard.m" \
    "$ROOT/LCOrbit/Core/LCOrbitWheel.m" \
    "$ROOT/LCOrbit/Core/LCOrbitPlatformShim.m" \
    "$ROOT/LCOrbit/Core/LCOrbitSharedTweaksViewController.m" \
    "$ROOT/LCOrbit/Core/LCOrbitTweakAudit.m" \
    "$ROOT/LCOrbit/Core/LCOrbitTweakCenter.m" \
    "$ROOT/LCOrbit/Core/LCOrbitTweakCenterViews.m" \
    "$ROOT/LCOrbit/Core/LCOrbitTweakSync.m" \
    "$ROOT/LCFloatingMenu/LCFloatingMenu.m" \
    "$ROOT/LCFloatingMenu/LCFloatingMenuModule.m" \
    "$ROOT/LCFloatingMenu/FMKit.m" \
    "$ROOT/LCFloatingMenu/FMSystemHooks.m" \
    "$ROOT/LCFloatingMenu/FMManager+Apps.m" \
    "$ROOT/LCFloatingMenu/FMManager+EdgeHandle.m" \
    "$ROOT/LCFloatingMenu/FMManager+Gesture.m" \
    "$ROOT/LCFloatingMenu/FMManager+Orb.m" \
    "$ROOT/LCFloatingMenu/FMManager+Panel.m" \
    "$ROOT/LCFloatingMenu/FMManager+Settings.m" \
    "$ROOT/LCFloatingMenu/FMManager+UI.m" \
    "$ROOT/LCFloatingMenu/FMManager+Wheel.m" \
    "$ROOT/LCFloatingMenu/FMSettingsRoot.m" \
    "$ROOT/LCFloatingMenu/FMSettingsSection.m" \
    "$ROOT/LCFloatingMenu/FMSettingsComponents.m" \
    "$ROOT/LCFloatingMenu/FMDockPreview.m" \
    "$ROOT/LCFloatingMenu/FMDockSettings.m" \
    "$ROOT/LCFloatingMenu/FMWheelSettings.m" \
    -o "$OUT"
file "$OUT"
xcrun lipo -info "$OUT"
