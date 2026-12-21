#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

@interface DeviceListDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSTextView *textView;
@property(nonatomic, strong) AVCaptureDeviceDiscoverySession *discovery;
@property(nonatomic, strong) id connectionObserver;
- (void)refreshDevices;
@end

@implementation DeviceListDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 780, 500)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"DIT Studio — доступные видеоустройства";
    [self.window center];

    NSView *content = self.window.contentView;
    NSButton *refresh = [NSButton buttonWithTitle:@"Обновить список" target:self action:@selector(refreshDevices)];
    refresh.frame = NSMakeRect(20, content.bounds.size.height - 44, 150, 28);
    refresh.autoresizingMask = NSViewMinYMargin;
    [content addSubview:refresh];

    self.textView = [[NSTextView alloc] initWithFrame:NSZeroRect];
    self.textView.editable = NO;
    self.textView.selectable = YES;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 20, content.bounds.size.width - 40, content.bounds.size.height - 80)];
    scroll.hasVerticalScroller = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.documentView = self.textView;
    [content addSubview:scroll];

    __weak DeviceListDelegate *weakSelf = self;
    self.connectionObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVCaptureDeviceWasConnectedNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) { (void)note; [weakSelf refreshDevices]; }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(deviceDisconnected:)
        name:AVCaptureDeviceWasDisconnectedNotification object:nil];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self refreshDevices];
}

- (void)deviceDisconnected:(NSNotification *)note {
    (void)note;
    [self refreshDevices];
}

- (void)refreshDevices {
    NSArray<AVCaptureDeviceType> *types = @[
        AVCaptureDeviceTypeBuiltInWideAngleCamera,
        AVCaptureDeviceTypeExternal,
    ];
    self.discovery = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:types
        mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];

    NSMutableString *text = [NSMutableString stringWithFormat:@"Найдено видеоустройств: %lu\n\n", (unsigned long)self.discovery.devices.count];
    for (AVCaptureDevice *device in self.discovery.devices) {
        [text appendFormat:@"Имя: %@\nID: %@\nТип: %@\nПодключено: %@\n",
            device.localizedName, device.uniqueID, device.deviceType,
            device.isConnected ? @"да" : @"нет"];
        if (device.transportType != 0) {
            [text appendFormat:@"Транспорт: 0x%08x\n", device.transportType];
        }
        [text appendFormat:@"Форматы: %lu\n", (unsigned long)device.formats.count];
        for (AVCaptureDeviceFormat *format in device.formats) {
            CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription);
            [text appendFormat:@"  %u × %u, %@\n", dimensions.width, dimensions.height,
                CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_422YpCbCr8 ? @"UYVY" :
                CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ? @"420v" :
                [NSString stringWithFormat:@"FourCC 0x%08x", CMFormatDescriptionGetMediaSubType(format.formatDescription)]];
            for (AVFrameRateRange *range in format.videoSupportedFrameRateRanges) {
                [text appendFormat:@"    FPS: %.3f–%.3f\n", range.minFrameRate, range.maxFrameRate];
            }
        }
        [text appendString:@"\n"];
    }
    if (self.discovery.devices.count == 0) {
        [text appendString:@"Камеры не найдены. Проверьте подключение и разрешение macOS на доступ к камере.\n"];
    }
    self.textView.string = text;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    if (self.connectionObserver) [[NSNotificationCenter defaultCenter] removeObserver:self.connectionObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end

int main() {
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];
        DeviceListDelegate *delegate = [[DeviceListDelegate alloc] init];
        application.delegate = delegate;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        [application run];
    }
    return 0;
}
