#!/bin/bash
# Builds "TextSize.app", a menu bar scaler for a 1080p external monitor.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$(mktemp -d)"
APP="$OUT/TextSize.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ICONS="$OUT/icon.iconset"
mkdir "$ICONS"
for n in 16 32 128 256 512; do
  sips -z $n $n "$DIR/icon.png" --out "$ICONS/icon_${n}x${n}.png" >/dev/null
  sips -z $((n*2)) $((n*2)) "$DIR/icon.png" --out "$ICONS/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$ICONS" -o "$APP/Contents/Resources/icon.icns"
SRC="$(mktemp -d)/main.m"

cat > "$SRC" <<'EOF'
#import <Cocoa/Cocoa.h>

// Private macOS classes (undocumented; an update may break them)
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) NSString *name;
@property(retain) dispatch_queue_t queue;
@property unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(retain) NSArray *modes;
@property unsigned int hiDPI;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@property(readonly) CGDirectDisplayID displayID;
@end

// Smallest text first, biggest text last
static const int W[] = {1920, 1760, 1600, 1440, 1280};
static const int H[] = {1080,  990,  900,  810,  720};
static const int COUNT = 5;
static const unsigned int VENDOR = 0x1234;

@interface App : NSObject <NSApplicationDelegate>
@property NSStatusItem *item;
@property CGVirtualDisplay *screen;
@property int level;
@end

@implementation App

- (void)alert:(NSString *)text {
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *a = [NSAlert new];
    a.messageText = text;
    [a runModal];
}

- (CGDirectDisplayID)monitor {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGGetOnlineDisplayList(16, ids, &n);
    for (uint32_t i = 0; i < n; i++)
        if (!CGDisplayIsBuiltin(ids[i]) && CGDisplayVendorNumber(ids[i]) != VENDOR)
            return ids[i];
    return kCGNullDirectDisplay;
}

- (CGDirectDisplayID)laptop {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGGetOnlineDisplayList(16, ids, &n);
    for (uint32_t i = 0; i < n; i++)
        if (CGDisplayIsBuiltin(ids[i])) return ids[i];
    return kCGNullDirectDisplay;
}

- (BOOL)createScreen {
    if (self.screen) return YES;
    Class DC = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class MC = NSClassFromString(@"CGVirtualDisplayMode");
    Class SC = NSClassFromString(@"CGVirtualDisplaySettings");
    Class VC = NSClassFromString(@"CGVirtualDisplay");
    if (!DC || !MC || !SC || !VC) return NO;

    CGVirtualDisplayDescriptor *d = [DC new];
    d.name = @"TextSize Screen";
    d.queue = dispatch_get_main_queue();
    d.maxPixelsWide = 3840;
    d.maxPixelsHigh = 2160;
    d.sizeInMillimeters = CGSizeMake(530, 300);
    d.vendorID = VENDOR;
    d.productID = 1;
    d.serialNum = 1;

    NSMutableArray *modes = [NSMutableArray array];
    for (int i = 0; i < COUNT; i++) {
        [modes addObject:[[MC alloc] initWithWidth:W[i] * 2 height:H[i] * 2 refreshRate:60]];
        [modes addObject:[[MC alloc] initWithWidth:W[i] height:H[i] refreshRate:60]];
    }
    CGVirtualDisplaySettings *s = [SC new];
    s.hiDPI = 1;
    s.modes = modes;

    self.screen = [[VC alloc] initWithDescriptor:d];
    if (![self.screen applySettings:s]) self.screen = nil;
    return self.screen != nil;
}

- (void)apply {
    CGDirectDisplayID real = [self monitor];
    if (!real) { [self alert:@"No external monitor found."]; return; }
    // Remember which side of the MacBook the monitor is on, before anything changes
    CGDirectDisplayID lap = [self laptop];
    CGDirectDisplayID src = CGDisplayMirrorsDisplay(real) ?: real;
    BOOL keep = lap && src != lap && !CGDisplayMirrorsDisplay(lap);
    CGRect B = CGDisplayBounds(lap), E = CGDisplayBounds(src);
    BOOL wasMain = CGDisplayIsMain(src);
    int side = CGRectGetMinX(E) >= CGRectGetMaxX(B) ? 0 :
               CGRectGetMaxX(E) <= CGRectGetMinX(B) ? 1 :
               CGRectGetMaxY(E) <= CGRectGetMinY(B) ? 2 : 3;
    double shift = side < 2 ? CGRectGetMidY(E) - CGRectGetMidY(B)
                            : CGRectGetMidX(E) - CGRectGetMidX(B);

    if (![self createScreen]) { [self alert:@"This macOS version refused to create a virtual screen."]; return; }

    // Give macOS a moment to register the new screen
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        CGDirectDisplayID v = self.screen.displayID;
        NSDictionary *opt = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES};
        CFArrayRef all = CGDisplayCopyAllDisplayModes(v, (__bridge CFDictionaryRef)opt);
        CGDisplayModeRef pick = NULL;
        for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
            CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(all, i);
            if (CGDisplayModeGetWidth(m) == (size_t)W[self.level] &&
                CGDisplayModeGetPixelWidth(m) == (size_t)W[self.level] * 2) { pick = m; break; }
        }
        if (pick) {
            CGDisplayConfigRef c;
            CGBeginDisplayConfiguration(&c);
            CGConfigureDisplayWithDisplayMode(c, v, pick, NULL);
            CGConfigureDisplayMirrorOfDisplay(c, real, v);
            // "ForAppOnly": quitting the app restores your normal setup
            CGCompleteDisplayConfiguration(c, kCGConfigureForAppOnly);
            // Second pass: macOS can override positions while the size is changing
            if (keep) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 3 / 2), dispatch_get_main_queue(), ^{
                CGDisplayConfigRef c;
                CGBeginDisplayConfiguration(&c);
                CGConfigureDisplayMirrorOfDisplay(c, lap, kCGNullDirectDisplay);
                int w = W[self.level], h = H[self.level];
                int bw = B.size.width, bh = B.size.height;
                int x = side == 0 ? bw : side == 1 ? -w : (int)(bw / 2.0 + shift - w / 2.0);
                int y = side == 2 ? -h : side == 3 ? bh : (int)(bh / 2.0 + shift - h / 2.0);
                // Whichever screen was the main one stays at 0,0
                CGConfigureDisplayOrigin(c, v, wasMain ? 0 : x, wasMain ? 0 : y);
                CGConfigureDisplayOrigin(c, lap, wasMain ? -x : 0, wasMain ? -y : 0);
                CGCompleteDisplayConfiguration(c, kCGConfigureForAppOnly);
            });
        } else {
            [self alert:@"That sharp (HiDPI) size is not available."];
        }
        if (all) CFRelease(all);
        [self buildMenu];
    });
}

- (void)setSize:(int)level {
    self.level = MAX(0, MIN(COUNT - 1, level));
    [NSUserDefaults.standardUserDefaults setInteger:self.level forKey:@"level"];
    [self apply];
}
- (void)bigger { [self setSize:self.level + 1]; }
- (void)smaller { [self setSize:self.level - 1]; }
- (void)slide:(NSSlider *)sl {
    [self.item.menu cancelTracking];
    [self setSize:(int)lround(sl.doubleValue)];
}

- (void)off {
    CGDirectDisplayID real = [self monitor];
    if (real) {
        CGDisplayConfigRef c;
        CGBeginDisplayConfiguration(&c);
        CGConfigureDisplayMirrorOfDisplay(c, real, kCGNullDirectDisplay);
        CGCompleteDisplayConfiguration(c, kCGConfigureForAppOnly);
    }
    self.screen = nil;
    [self buildMenu];
}

- (NSMenuItem *)add:(NSMenu *)menu title:(NSString *)t action:(SEL)a key:(NSString *)k {
    NSMenuItem *m = [menu addItemWithTitle:t action:a keyEquivalent:k];
    m.target = self;
    return m;
}

- (void)buildMenu {
    NSMenu *menu = [NSMenu new];
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 54)];
    NSString *t = [NSString stringWithFormat:@"Size: %d × %d", W[self.level], H[self.level]];
    NSTextField *label = [NSTextField labelWithString:t];
    label.frame = NSMakeRect(16, 30, 210, 18);
    NSSlider *sl = [NSSlider sliderWithValue:self.level minValue:0 maxValue:COUNT - 1
                                      target:self action:@selector(slide:)];
    sl.frame = NSMakeRect(16, 4, 208, 24);
    sl.numberOfTickMarks = COUNT;
    sl.allowsTickMarkValuesOnly = YES;
    sl.continuous = NO; // apply when you let go
    [box addSubview:label];
    [box addSubview:sl];
    [menu addItemWithTitle:@"" action:nil keyEquivalent:@""].view = box;
    [self add:menu title:@"Bigger text" action:@selector(bigger) key:@"="];
    [self add:menu title:@"Smaller text" action:@selector(smaller) key:@"-"];
    [menu addItem:NSMenuItem.separatorItem];
    [self add:menu title:@"Turn off scaling" action:@selector(off) key:@""];
    [menu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    self.item.menu = menu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage *icon = [[NSBundle.mainBundle imageForResource:@"icon"] copy];
    icon.size = NSMakeSize(20, 20);
    if (icon) self.item.button.image = icon;
    else self.item.button.title = @"Aa";
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    int saved = [u objectForKey:@"level"] ? (int)[u integerForKey:@"level"] : 2;
    self.level = MAX(0, MIN(COUNT - 1, saved));
    [self buildMenu];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        App *d = [App new];
        app.delegate = d;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
EOF

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>TextSize</string>
<key>CFBundleIdentifier</key><string>local.textsize</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF

clang -fobjc-arc -framework Cocoa "$SRC" -o "$APP/Contents/MacOS/TextSize"
codesign --force --sign - "$APP"
ln -s /Applications "$OUT/Applications"
rm -rf "$ICONS"
hdiutil create -volname TextSize -srcfolder "$OUT" -ov -format UDZO "$DIR/TextSize.dmg"
open "$DIR/TextSize.dmg"
echo "Done. Drag TextSize onto Applications."
