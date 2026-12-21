#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <QuartzCore/QuartzCore.h>

@interface DeviceListDelegate : NSObject <NSApplicationDelegate, AVCaptureVideoDataOutputSampleBufferDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) AVCaptureDeviceDiscoverySession *discovery;
@property(nonatomic, strong) id connectionObserver;
@property(nonatomic, strong) NSPopUpButton *devicePicker;
@property(nonatomic, strong) AVCaptureDevice *selectedDevice;
@property(nonatomic, strong) AVCaptureSession *captureSession;
@property(nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@property(nonatomic, strong) NSView *previewContainer;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSButton *startButton;
@property(nonatomic, strong) NSButton *stopButton;
@property(nonatomic) uint64_t frameCount;
@property(nonatomic) CFAbsoluteTime lastStatusUpdate;
- (void)refreshDevices;
- (void)startPreview;
- (void)stopPreview;
@end

@implementation DeviceListDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 960, 680)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"DIT Studio — camera preview prototype";
    self.window.minSize = NSMakeSize(640, 480);
    [self.window center];

    NSView *content = self.window.contentView;
    CGFloat top = content.bounds.size.height - 44;
    self.devicePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, top, 390, 28) pullsDown:NO];
    self.devicePicker.target = self;
    self.devicePicker.action = @selector(deviceSelectionChanged:);
    self.devicePicker.autoresizingMask = NSViewMinYMargin | NSViewWidthSizable;
    [content addSubview:self.devicePicker];

    NSButton *refresh = [NSButton buttonWithTitle:@"Обновить" target:self action:@selector(refreshDevices)];
    refresh.frame = NSMakeRect(420, top, 100, 28);
    refresh.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:refresh];

    self.startButton = [NSButton buttonWithTitle:@"Начать preview" target:self action:@selector(startPreview)];
    self.startButton.frame = NSMakeRect(530, top, 140, 28);
    self.startButton.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.startButton];

    self.stopButton = [NSButton buttonWithTitle:@"Остановить" target:self action:@selector(stopPreview)];
    self.stopButton.frame = NSMakeRect(680, top, 110, 28);
    self.stopButton.enabled = NO;
    self.stopButton.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.stopButton];

    self.statusLabel = [NSTextField labelWithString:@"Выберите устройство. Камера запускается только после нажатия кнопки."];
    self.statusLabel.frame = NSMakeRect(20, top - 30, content.bounds.size.width - 40, 20);
    self.statusLabel.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [content addSubview:self.statusLabel];

    self.previewContainer = [[NSView alloc] initWithFrame:NSMakeRect(20, 20, content.bounds.size.width - 40, content.bounds.size.height - 110)];
    self.previewContainer.wantsLayer = YES;
    self.previewContainer.layer = [CALayer layer];
    self.previewContainer.layer.backgroundColor = NSColor.blackColor.CGColor;
    self.previewContainer.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:self.previewContainer];

    __weak DeviceListDelegate *weakSelf = self;
    self.connectionObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVCaptureDeviceWasConnectedNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) { (void)note; [weakSelf refreshDevices]; }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(deviceDisconnected:)
        name:AVCaptureDeviceWasDisconnectedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionRuntimeError:)
        name:AVCaptureSessionRuntimeErrorNotification object:nil];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self refreshDevices];
}

- (void)deviceSelectionChanged:(NSPopUpButton *)sender {
    NSString *deviceID = sender.selectedItem.representedObject;
    for (AVCaptureDevice *device in self.discovery.devices) {
        if ([device.uniqueID isEqualToString:deviceID]) {
            if (self.captureSession) [self stopPreview];
            self.selectedDevice = device;
            self.startButton.enabled = YES;
            self.statusLabel.stringValue = [NSString stringWithFormat:@"Выбрана %@. Нажмите «Начать preview».", device.localizedName];
            return;
        }
    }
    self.selectedDevice = nil;
    self.startButton.enabled = NO;
    self.statusLabel.stringValue = @"Выберите камеру из списка.";
}

- (void)deviceDisconnected:(NSNotification *)note {
    AVCaptureDevice *device = note.object;
    if ([device.uniqueID isEqualToString:self.selectedDevice.uniqueID]) {
        [self stopPreview];
        self.statusLabel.stringValue = @"Камера отключена. Подключите устройство и нажмите «Обновить».";
    }
    [self refreshDevices];
}

- (void)refreshDevices {
    NSString *previousID = self.selectedDevice.uniqueID ?: self.devicePicker.selectedItem.representedObject;
    self.discovery = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[
        AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal
    ] mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];

    [self.devicePicker removeAllItems];
    [self.devicePicker addItemWithTitle:@"Выберите камеру…"];
    self.devicePicker.lastItem.enabled = NO;
    NSInteger restoreIndex = NSNotFound;
    for (AVCaptureDevice *device in self.discovery.devices) {
        [self.devicePicker addItemWithTitle:device.localizedName];
        self.devicePicker.lastItem.representedObject = device.uniqueID;
        if ([device.uniqueID isEqualToString:previousID]) restoreIndex = self.devicePicker.numberOfItems - 1;
    }
    if (restoreIndex != NSNotFound) {
        [self.devicePicker selectItemAtIndex:restoreIndex];
        self.selectedDevice = self.discovery.devices[restoreIndex - 1];
    } else {
        [self.devicePicker selectItemAtIndex:0];
        self.selectedDevice = nil;
    }
    self.startButton.enabled = self.selectedDevice != nil;
    if (self.selectedDevice && !self.captureSession) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Выбрана %@. Нажмите «Начать preview».", self.selectedDevice.localizedName];
    } else if (self.discovery.devices.count == 0) {
        self.statusLabel.stringValue = @"Камеры не найдены. Проверьте подключение и разрешение macOS на камеру.";
    }
}

- (void)startPreview {
    AVCaptureDevice *device = self.selectedDevice;
    if (!device || !device.isConnected) {
        self.statusLabel.stringValue = @"Выбранная камера недоступна. Обновите список устройств.";
        return;
    }
    [self stopPreview];
    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    if (!input) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Не удалось открыть %@: %@", device.localizedName, error.localizedDescription ?: @"неизвестная ошибка"];
        return;
    }

    AVCaptureSession *session = [[AVCaptureSession alloc] init];
    session.sessionPreset = AVCaptureSessionPreset640x480;
    if (![session canAddInput:input]) {
        self.statusLabel.stringValue = @"AVFoundation не разрешил добавить выбранную камеру.";
        return;
    }
    [session beginConfiguration];
    [session addInput:input];

    AVCaptureVideoDataOutput *output = [[AVCaptureVideoDataOutput alloc] init];
    output.videoSettings = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) };
    output.alwaysDiscardsLateVideoFrames = YES;
    dispatch_queue_t outputQueue = dispatch_queue_create("studio.dit.preview.frames", DISPATCH_QUEUE_SERIAL);
    if (![session canAddOutput:output]) {
        [session commitConfiguration];
        self.statusLabel.stringValue = @"AVFoundation не разрешил получать видеокадры.";
        return;
    }
    [session addOutput:output];
    [output setSampleBufferDelegate:self queue:outputQueue];
    [session commitConfiguration];

    AVCaptureVideoPreviewLayer *layer = [AVCaptureVideoPreviewLayer layerWithSession:session];
    layer.videoGravity = AVLayerVideoGravityResizeAspect;
    layer.frame = self.previewContainer.bounds;
    layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [self.previewContainer.layer addSublayer:layer];
    self.captureSession = session;
    self.previewLayer = layer;
    self.frameCount = 0;
    self.lastStatusUpdate = CFAbsoluteTimeGetCurrent();
    self.startButton.enabled = NO;
    self.stopButton.enabled = YES;
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Запрашиваю кадры с %@…", device.localizedName];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [session startRunning];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.captureSession == session && !session.isRunning) {
                self.statusLabel.stringValue = @"Не удалось запустить захват. Проверьте доступ камеры и журнал системных ошибок.";
                self.startButton.enabled = YES;
                self.stopButton.enabled = NO;
            }
        });
    });
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection {
    (void)output; (void)sampleBuffer; (void)connection;
    uint64_t count = ++self.frameCount;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - self.lastStatusUpdate < 1.0) return;
    self.lastStatusUpdate = now;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.captureSession) self.statusLabel.stringValue = [NSString stringWithFormat:@"Получаю кадры с %@ — %llu кадров", self.selectedDevice.localizedName, count];
    });
}

- (void)sessionRuntimeError:(NSNotification *)notification {
    NSError *error = notification.userInfo[AVCaptureSessionErrorKey];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Ошибка видеопотока: %@", error.localizedDescription ?: @"неизвестная ошибка"];
}

- (void)stopPreview {
    AVCaptureSession *session = self.captureSession;
    self.captureSession = nil;
    [self.previewLayer removeFromSuperlayer];
    self.previewLayer = nil;
    if (session) {
        for (AVCaptureOutput *output in session.outputs) {
            if ([output isKindOfClass:AVCaptureVideoDataOutput.class]) [(AVCaptureVideoDataOutput *)output setSampleBufferDelegate:nil queue:NULL];
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ if (session.isRunning) [session stopRunning]; });
    }
    self.startButton.enabled = self.selectedDevice != nil;
    self.stopButton.enabled = NO;
    if (self.selectedDevice) self.statusLabel.stringValue = [NSString stringWithFormat:@"Preview остановлен: %@", self.selectedDevice.localizedName];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self stopPreview];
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
