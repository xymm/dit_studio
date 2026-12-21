#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

@interface DeviceListDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSTextView *textView;
@property(nonatomic, strong) AVCaptureDeviceDiscoverySession *discovery;
@property(nonatomic, strong) id connectionObserver;
@property(nonatomic, strong) NSPopUpButton *devicePicker;
@property(nonatomic, strong) AVCaptureDevice *selectedDevice;
@property(nonatomic, strong) AVCaptureSession *captureSession;
@property(nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@property(nonatomic, strong) NSView *previewContainer;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSButton *startButton;
- (void)refreshDevices;
- (void)startPreview;
- (void)stopPreview;
@end

@implementation DeviceListDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 780, 500)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"DIT Studio — выбор камеры и preview";
    [self.window center];

    NSView *content = self.window.contentView;
    self.devicePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, content.bounds.size.height - 44, 390, 28) pullsDown:NO];
    self.devicePicker.autoresizingMask = NSViewMinYMargin | NSViewWidthSizable;
    self.devicePicker.target = self;
    self.devicePicker.action = @selector(deviceSelectionChanged:);
    [content addSubview:self.devicePicker];

    NSButton *refresh = [NSButton buttonWithTitle:@"Обновить" target:self action:@selector(refreshDevices)];
    refresh.frame = NSMakeRect(420, content.bounds.size.height - 44, 100, 28);
    refresh.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:refresh];

    self.startButton = [NSButton buttonWithTitle:@"Начать preview" target:self action:@selector(startPreview)];
    self.startButton.frame = NSMakeRect(530, content.bounds.size.height - 44, 140, 28);
    self.startButton.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.startButton];

    self.statusLabel = [NSTextField labelWithString:@"Выберите камеру и нажмите «Начать preview». Видеопоток пока не запущен."];
    self.statusLabel.frame = NSMakeRect(20, content.bounds.size.height - 74, content.bounds.size.width - 40, 20);
    self.statusLabel.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [content addSubview:self.statusLabel];

    self.previewContainer = [[NSView alloc] initWithFrame:NSMakeRect(20, 130, content.bounds.size.width - 40, content.bounds.size.height - 220)];
    self.previewContainer.wantsLayer = YES;
    self.previewContainer.layer.backgroundColor = NSColor.blackColor.CGColor;
    self.previewContainer.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:self.previewContainer];

    self.textView = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 20, content.bounds.size.width - 40, 100)];
    self.textView.editable = NO;
    self.textView.selectable = YES;
    self.textView.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    self.textView.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [content addSubview:self.textView];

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

- (void)deviceSelectionChanged:(NSPopUpButton *)sender {
    NSString *deviceID = sender.selectedItem.representedObject;
    for (AVCaptureDevice *device in self.discovery.devices) {
        if ([device.uniqueID isEqualToString:deviceID]) {
            self.selectedDevice = device;
            self.startButton.enabled = YES;
            self.statusLabel.stringValue = [NSString stringWithFormat:@"Выбрана камера: %@", device.localizedName];
            return;
        }
    }
    self.selectedDevice = nil;
    self.startButton.enabled = NO;
}

- (void)deviceDisconnected:(NSNotification *)note {
    (void)note;
    [self refreshDevices];
}

- (void)refreshDevices {
    NSString *previousID = self.selectedDevice.uniqueID ?: self.devicePicker.selectedItem.representedObject;
    NSArray<AVCaptureDeviceType> *types = @[
        AVCaptureDeviceTypeBuiltInWideAngleCamera,
        AVCaptureDeviceTypeExternal,
    ];
    self.discovery = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:types
        mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];

    [self.devicePicker removeAllItems];
    [self.devicePicker addItemWithTitle:@"Выберите камеру…"];
    self.devicePicker.lastItem.enabled = NO;
    NSInteger restoreIndex = NSNotFound;
    NSMutableString *text = [NSMutableString stringWithFormat:@"Найдено видеоустройств: %lu\n", (unsigned long)self.discovery.devices.count];
    for (AVCaptureDevice *device in self.discovery.devices) {
        [self.devicePicker addItemWithTitle:device.localizedName];
        self.devicePicker.lastItem.representedObject = device.uniqueID;
        if ([device.uniqueID isEqualToString:previousID]) restoreIndex = self.devicePicker.numberOfItems - 1;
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
    if (restoreIndex != NSNotFound) {
        [self.devicePicker selectItemAtIndex:restoreIndex];
        self.selectedDevice = self.discovery.devices[restoreIndex - 1];
    } else {
        [self.devicePicker selectItemAtIndex:0];
        self.selectedDevice = nil;
        if (self.captureSession) [self stopPreview];
    }
    self.startButton.enabled = self.selectedDevice != nil;
    if (self.selectedDevice) self.statusLabel.stringValue = [NSString stringWithFormat:@"Выбрана камера: %@", self.selectedDevice.localizedName];
}

- (void)startPreview {
    AVCaptureDevice *device = self.selectedDevice;
    if (!device) return;
    [self stopPreview];

    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    if (!input) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Не удалось открыть %@: %@", device.localizedName, error.localizedDescription ?: @"неизвестная ошибка"];
        return;
    }
    AVCaptureSession *session = [[AVCaptureSession alloc] init];
    if (![session canAddInput:input]) {
        self.statusLabel.stringValue = @"AVFoundation не разрешил добавить выбранную камеру.";
        return;
    }
    [session addInput:input];
    AVCaptureVideoPreviewLayer *layer = [AVCaptureVideoPreviewLayer layerWithSession:session];
    layer.videoGravity = AVLayerVideoGravityResizeAspect;
    layer.frame = self.previewContainer.bounds;
    layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [self.previewContainer.layer addSublayer:layer];
    self.captureSession = session;
    self.previewLayer = layer;
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Запуск потока: %@…", device.localizedName];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [session startRunning];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.captureSession == session) {
                self.statusLabel.stringValue = session.isRunning
                    ? [NSString stringWithFormat:@"Live preview: %@", device.localizedName]
                    : @"Не удалось запустить видеопоток.";
            }
        });
    });
}

- (void)stopPreview {
    AVCaptureSession *session = self.captureSession;
    self.captureSession = nil;
    [self.previewLayer removeFromSuperlayer];
    self.previewLayer = nil;
    if (session.isRunning) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [session stopRunning]; });
    }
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
