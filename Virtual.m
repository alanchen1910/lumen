#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

// macOS exposes these virtual display classes at runtime without public headers.
@interface LumenVirtual : NSObject
- (instancetype)initWithDescriptor:(id)descriptor;
- (instancetype)initWithWidth:(unsigned)width height:(unsigned)height refreshRate:(double)hz;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
@end

static id retainedDisplays[2];

uint32_t createStackDisplay(int index) {
    @try {
        Class descriptor = NSClassFromString(@"CGVirtualDisplayDescriptor");
        Class display = NSClassFromString(@"CGVirtualDisplay");
        Class mode = NSClassFromString(@"CGVirtualDisplayMode");
        Class settings = NSClassFromString(@"CGVirtualDisplaySettings");
        if (!descriptor || !display || !mode || !settings) return 0;
        id config = [descriptor new];
        [config setValue:index ? @"Lumen Upper" : @"Lumen Lower" forKey:@"name"];
        [config setValue:@2560 forKey:@"maxPixelsWide"];
        [config setValue:@1080 forKey:@"maxPixelsHigh"];
        [config setValue:@(0x4c55) forKey:@"vendorID"];
        [config setValue:@(0x2109) forKey:@"productID"];
        [config setValue:@(1001+index) forKey:@"serialNum"];
        [config setValue:dispatch_get_main_queue() forKey:@"queue"];
        [config setValue:[NSValue valueWithSize:NSMakeSize(640,270)] forKey:@"sizeInMillimeters"];
        LumenVirtual *monitor = [[display alloc] initWithDescriptor:config];
        if (!monitor) return 0;
        id options = [settings new];
        id nativeMode = [[mode alloc] initWithWidth:2560 height:1080 refreshRate:60.0];
        [options setValue:@[nativeMode] forKey:@"modes"];
        [options setValue:@0 forKey:@"hiDPI"];
        if (![monitor applySettings:options]) return 0;
        if (index < 0 || index > 1) return 0;
        retainedDisplays[index] = monitor;
        return [monitor displayID];
    } @catch (NSException *exception) {
        NSLog(@"Virtual display error %@", exception.reason);
        return 0;
    }
}

void releaseStackDisplays(void) { retainedDisplays[1] = nil; retainedDisplays[0] = nil; }
