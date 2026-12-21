#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>

@interface DeviceListDelegate : NSObject <NSApplicationDelegate, AVCaptureVideoDataOutputSampleBufferDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) AVCaptureDeviceDiscoverySession *discovery;
@property(nonatomic, strong) id connectionObserver;
@property(nonatomic, strong) NSPopUpButton *devicePicker;
@property(nonatomic, strong) NSPopUpButton *layoutPicker;
@property(nonatomic, strong) NSPopUpButton *rotationPicker;
@property(nonatomic, strong) AVCaptureDevice *selectedDevice;
@property(nonatomic, strong) AVCaptureSession *captureSession;
@property(nonatomic, strong) NSView *gridContainer;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSButton *startButton;
@property(nonatomic, strong) NSButton *stopButton;
@property(nonatomic, strong) NSMutableArray<NSView *> *cells;
@property(nonatomic, strong) NSMutableArray<NSPopUpButton *> *cellToolPickers;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *cellModes;
@property(nonatomic, strong) NSMutableArray<CALayer *> *cellImageLayers;
@property(nonatomic, strong) CIContext *ciContext;
@property(nonatomic, strong) CIColorKernel *falseColorKernel;
@property(nonatomic, strong) id latestFalseColor;
@property(nonatomic, strong) NSTimer *signalTimer;
@property(nonatomic) NSInteger rotationDegrees;
@property(nonatomic) uint64_t frameCount;
@property(nonatomic) uint64_t fpsWindowFrames;
@property(nonatomic) CFAbsoluteTime lastFrameTime;
@property(nonatomic) CFAbsoluteTime captureStartedAt;
@property(nonatomic) CFAbsoluteTime fpsWindowStart;
@property(nonatomic) CFAbsoluteTime lastFalseColorUpdate;
- (void)refreshDevices;
- (void)startPreview;
- (void)stopPreview;
- (void)buildGrid;
- (void)updateCell:(NSUInteger)index;
- (void)layoutCells;
@end

@implementation DeviceListDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.cells = [NSMutableArray array];
    self.cellToolPickers = [NSMutableArray array];
    self.cellModes = [NSMutableArray arrayWithObjects:@0, @0, @0, @0, @0, @0, nil];
    self.cellImageLayers = [NSMutableArray array];
    self.ciContext = [CIContext contextWithOptions:@{
        kCIContextWorkingColorSpace: [NSNull null],
        kCIContextOutputColorSpace: [NSNull null]
    }];
    NSString *kernelSource = @"kernel vec4 exposureFalseColor(__sample s) { float y = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)); vec3 p=vec3(0.55,0.0,0.75), b=vec3(0.0,0.15,0.90), c=vec3(0.0,0.75,0.90), g=vec3(0.0,0.65,0.20), n=vec3(0.5), yl=vec3(0.95,0.90,0.05), o=vec3(1.0,0.45,0.0), r=vec3(0.95,0.02,0.02), m=vec3(1.0,0.0,1.0); vec3 v; if(y<0.04) v=mix(p,b,smoothstep(0.0,0.04,y)); else if(y<0.16) v=mix(b,c,smoothstep(0.04,0.16,y)); else if(y<0.36) v=mix(c,g,smoothstep(0.16,0.36,y)); else if(y<0.50) v=mix(g,n,smoothstep(0.36,0.50,y)); else if(y<0.66) v=mix(n,yl,smoothstep(0.50,0.66,y)); else if(y<0.82) v=mix(yl,o,smoothstep(0.66,0.82,y)); else if(y<0.94) v=mix(o,r,smoothstep(0.82,0.94,y)); else v=mix(r,m,smoothstep(0.94,1.0,y)); return vec4(v,s.a); }";
    self.falseColorKernel = [CIColorKernel kernelWithString:kernelSource];

    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1120, 760)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"DIT Studio — prototype";
    self.window.minSize = NSMakeSize(680, 480);
    [self.window center];
    NSView *content = self.window.contentView;
    CGFloat top = content.bounds.size.height - 44;

    self.devicePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(18, top, 300, 28) pullsDown:NO];
    self.devicePicker.target = self;
    self.devicePicker.action = @selector(deviceSelectionChanged:);
    self.devicePicker.autoresizingMask = NSViewMinYMargin | NSViewWidthSizable;
    [content addSubview:self.devicePicker];

    self.layoutPicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(326, top, 100, 28) pullsDown:NO];
    for (NSString *layout in @[@"1×1", @"1×2", @"2×1", @"2×3", @"3×2"]) [self.layoutPicker addItemWithTitle:layout];
    self.layoutPicker.target = self;
    self.layoutPicker.action = @selector(layoutChanged:);
    self.layoutPicker.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.layoutPicker];

    self.rotationPicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(434, top, 150, 28) pullsDown:NO];
    for (NSString *title in @[@"Поворот 0°", @"Поворот 90°", @"Поворот 180°", @"Поворот 270°"]) [self.rotationPicker addItemWithTitle:title];
    self.rotationPicker.target = self;
    self.rotationPicker.action = @selector(rotationChanged:);
    self.rotationPicker.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.rotationPicker];

    NSButton *refresh = [NSButton buttonWithTitle:@"Обновить" target:self action:@selector(refreshDevices)];
    refresh.frame = NSMakeRect(594, top, 92, 28);
    refresh.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:refresh];

    self.startButton = [NSButton buttonWithTitle:@"Начать" target:self action:@selector(startPreview)];
    self.startButton.frame = NSMakeRect(694, top, 92, 28);
    self.startButton.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.startButton];

    self.stopButton = [NSButton buttonWithTitle:@"Остановить" target:self action:@selector(stopPreview)];
    self.stopButton.frame = NSMakeRect(794, top, 100, 28);
    self.stopButton.enabled = NO;
    self.stopButton.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
    [content addSubview:self.stopButton];

    self.statusLabel = [NSTextField labelWithString:@"Выберите устройство и начните preview."];
    self.statusLabel.frame = NSMakeRect(18, top - 30, content.bounds.size.width - 36, 20);
    self.statusLabel.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [content addSubview:self.statusLabel];

    self.gridContainer = [[NSView alloc] initWithFrame:NSMakeRect(18, 18, content.bounds.size.width - 36, content.bounds.size.height - 106)];
    self.gridContainer.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.gridContainer.postsFrameChangedNotifications = YES;
    [content addSubview:self.gridContainer];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(gridFrameChanged:) name:NSViewFrameDidChangeNotification object:self.gridContainer];

    __weak DeviceListDelegate *weakSelf = self;
    self.connectionObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVCaptureDeviceWasConnectedNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) { (void)note; [weakSelf refreshDevices]; }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(deviceDisconnected:)
        name:AVCaptureDeviceWasDisconnectedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionRuntimeError:)
        name:AVCaptureSessionRuntimeErrorNotification object:nil];
    [self buildGrid];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self refreshDevices];
}

- (void)layoutChanged:(NSPopUpButton *)sender { (void)sender; [self buildGrid]; }

- (void)rotationChanged:(NSPopUpButton *)sender {
    self.rotationDegrees = (NSInteger)sender.indexOfSelectedItem * 90;
    for (NSUInteger i = 0; i < self.cellImageLayers.count; ++i) {
        for (CALayer *child in self.cellImageLayers[i].sublayers) {
            if ([child isKindOfClass:AVCaptureVideoPreviewLayer.class]) {
                AVCaptureConnection *connection = [(AVCaptureVideoPreviewLayer *)child connection];
                CGFloat angle = (CGFloat)self.rotationDegrees;
                if (connection && [connection isVideoRotationAngleSupported:angle]) connection.videoRotationAngle = angle;
                else if (angle != 0) self.statusLabel.stringValue = @"Камера не поддерживает выбранный поворот.";
            }
        }
    }
}

- (void)buildGrid {
    for (NSView *view in self.gridContainer.subviews) [view removeFromSuperview];
    [self.cells removeAllObjects];
    [self.cellToolPickers removeAllObjects];
    [self.cellImageLayers removeAllObjects];
    NSInteger columns = 1, rows = 1;
    switch (self.layoutPicker.indexOfSelectedItem) {
        case 1: columns = 1; rows = 2; break;
        case 2: columns = 2; rows = 1; break;
        case 3: columns = 2; rows = 3; break;
        case 4: columns = 3; rows = 2; break;
        default: break;
    }
    for (NSInteger row = 0; row < rows; ++row) {
        for (NSInteger column = 0; column < columns; ++column) {
            NSUInteger index = (NSUInteger)(row * columns + column);
            NSView *cell = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 220)];
            cell.wantsLayer = YES;
            cell.layer = [CALayer layer];
            cell.layer.backgroundColor = NSColor.blackColor.CGColor;
            cell.layer.borderColor = [NSColor colorWithWhite:0.35 alpha:1.0].CGColor;
            cell.layer.borderWidth = 1;

            NSPopUpButton *tool = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(4, 0, 150, 25) pullsDown:NO];
            [tool addItemsWithTitles:@[@"Live preview", @"False color"]];
            [tool selectItemAtIndex:self.cellModes[index].integerValue];
            tool.tag = (NSInteger)index;
            tool.target = self;
            tool.action = @selector(cellToolChanged:);
            tool.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
            [cell addSubview:tool];

            CALayer *imageLayer = [CALayer layer];
            imageLayer.frame = NSMakeRect(0, 28, cell.bounds.size.width, cell.bounds.size.height - 28);
            imageLayer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
            imageLayer.contentsGravity = kCAGravityResizeAspect;
            imageLayer.backgroundColor = NSColor.blackColor.CGColor;
            [cell.layer addSublayer:imageLayer];
            cell.autoresizingMask = NSViewNotSizable;
            [self.gridContainer addSubview:cell];
            [self.cells addObject:cell];
            [self.cellToolPickers addObject:tool];
            [self.cellImageLayers addObject:imageLayer];
        }
    }
    [self layoutCells];
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
}

- (void)gridFrameChanged:(NSNotification *)notification { (void)notification; [self layoutCells]; }

- (void)layoutCells {
    NSInteger columns = self.layoutPicker.indexOfSelectedItem == 2 ? 2 :
        (self.layoutPicker.indexOfSelectedItem == 3 || self.layoutPicker.indexOfSelectedItem == 4 ? (self.layoutPicker.indexOfSelectedItem == 3 ? 2 : 3) : 1);
    NSInteger rows = self.cells.count / (NSUInteger)columns;
    const CGFloat gap = 6.0;
    CGFloat width = (NSWidth(self.gridContainer.bounds) - gap * (columns - 1)) / columns;
    CGFloat height = (NSHeight(self.gridContainer.bounds) - gap * (rows - 1)) / rows;
    for (NSUInteger index = 0; index < self.cells.count; ++index) {
        NSInteger row = (NSInteger)index / columns;
        NSInteger column = (NSInteger)index % columns;
        self.cells[index].frame = NSMakeRect(column * (width + gap), NSHeight(self.gridContainer.bounds) - (row + 1) * height - row * gap, width, height);
        NSPopUpButton *picker = self.cellToolPickers[index];
        picker.frame = NSMakeRect(4, height - 27, MIN(150, width - 8), 25);
        self.cellImageLayers[index].frame = NSMakeRect(0, 0, width, height - 29);
    }
}

- (void)cellToolChanged:(NSPopUpButton *)sender {
    NSUInteger index = (NSUInteger)sender.tag;
    if (index < self.cellModes.count) self.cellModes[index] = @(sender.indexOfSelectedItem);
    [self updateCell:index];
}

- (void)updateCell:(NSUInteger)index {
    if (index >= self.cells.count) return;
    CALayer *layer = self.cellImageLayers[index];
    [layer.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    layer.contents = nil;
    if (self.cellToolPickers[index].indexOfSelectedItem == 0) {
        if (self.captureSession) {
            AVCaptureVideoPreviewLayer *preview = [AVCaptureVideoPreviewLayer layerWithSession:self.captureSession];
            preview.videoGravity = AVLayerVideoGravityResizeAspect;
            preview.frame = layer.bounds;
            preview.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
            [layer addSublayer:preview];
            CGFloat angle = (CGFloat)self.rotationDegrees;
            AVCaptureConnection *connection = preview.connection;
            if (connection && [connection isVideoRotationAngleSupported:angle]) connection.videoRotationAngle = angle;
        }
    } else if (self.latestFalseColor) {
        layer.contents = self.latestFalseColor;
    }
}

- (void)deviceSelectionChanged:(NSPopUpButton *)sender {
    NSString *deviceID = sender.selectedItem.representedObject;
    for (AVCaptureDevice *device in self.discovery.devices) {
        if ([device.uniqueID isEqualToString:deviceID]) {
            if (self.captureSession) [self stopPreview];
            self.selectedDevice = device;
            self.startButton.enabled = YES;
            self.statusLabel.stringValue = [NSString stringWithFormat:@"Выбрана %@.", device.localizedName];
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
        self.statusLabel.stringValue = @"Камера отключена. Нажмите «Обновить».";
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
    if (self.selectedDevice && !self.captureSession) self.statusLabel.stringValue = [NSString stringWithFormat:@"Выбрана %@.", self.selectedDevice.localizedName];
    else if (!self.discovery.devices.count) self.statusLabel.stringValue = @"Камеры не найдены. Проверьте доступ macOS к камере.";
}

- (void)startPreview {
    AVCaptureDevice *device = self.selectedDevice;
    if (!device || !device.isConnected) { self.statusLabel.stringValue = @"Выбранная камера недоступна."; return; }
    [self stopPreview];
    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    if (!input) { self.statusLabel.stringValue = [NSString stringWithFormat:@"Не удалось открыть %@: %@", device.localizedName, error.localizedDescription ?: @"ошибка"]; return; }
    AVCaptureSession *session = [[AVCaptureSession alloc] init];
    if ([session canSetSessionPreset:AVCaptureSessionPreset640x480]) session.sessionPreset = AVCaptureSessionPreset640x480;
    if (![session canAddInput:input]) { self.statusLabel.stringValue = @"Не удалось добавить устройство к сессии."; return; }
    [session addInput:input];
    AVCaptureVideoDataOutput *output = [[AVCaptureVideoDataOutput alloc] init];
    output.videoSettings = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) };
    output.alwaysDiscardsLateVideoFrames = YES;
    dispatch_queue_t outputQueue = dispatch_queue_create("studio.dit.preview.frames", DISPATCH_QUEUE_SERIAL);
    if (![session canAddOutput:output]) { self.statusLabel.stringValue = @"Не удалось включить получение кадров."; return; }
    [session addOutput:output];
    [output setSampleBufferDelegate:self queue:outputQueue];
    self.captureSession = session;
    self.frameCount = 0;
    self.fpsWindowFrames = 0;
    self.lastFrameTime = 0;
    self.captureStartedAt = CFAbsoluteTimeGetCurrent();
    self.fpsWindowStart = self.captureStartedAt;
    self.lastFalseColorUpdate = 0;
    self.latestFalseColor = nil;
    self.startButton.enabled = NO;
    self.stopButton.enabled = YES;
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Запуск %@…", device.localizedName];
    for (NSUInteger i = 0; i < self.cells.count; ++i) [self updateCell:i];
    self.signalTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(checkSignalFreshness:) userInfo:nil repeats:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [session startRunning];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.captureSession == session && !session.isRunning) {
                self.statusLabel.stringValue = @"AVFoundation не запустил видеопоток.";
                self.startButton.enabled = YES;
                self.stopButton.enabled = NO;
            }
        });
    });
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection {
    (void)output; (void)connection;
    uint64_t count = ++self.frameCount;
    self.fpsWindowFrames++;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    self.lastFrameTime = now;
    CMFormatDescriptionRef description = CMSampleBufferGetFormatDescription(sampleBuffer);
    CMVideoDimensions dimensions = description ? CMVideoFormatDescriptionGetDimensions(description) : (CMVideoDimensions){0, 0};
    CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
    OSType pixelFormat = pixelBuffer ? CVPixelBufferGetPixelFormatType(pixelBuffer) : 0;

    id falseColor = nil;
    BOOL needsFalseColor = NO;
    for (NSPopUpButton *picker in self.cellToolPickers) if (picker.indexOfSelectedItem == 1) { needsFalseColor = YES; break; }
    if (needsFalseColor && self.falseColorKernel && now - self.lastFalseColorUpdate >= 0.1 && pixelBuffer) {
        self.lastFalseColorUpdate = now;
        CIImage *inputImage = [CIImage imageWithCVPixelBuffer:pixelBuffer];
        if (self.rotationDegrees == 90) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationRight];
        else if (self.rotationDegrees == 180) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationDown];
        else if (self.rotationDegrees == 270) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationLeft];
        CGRect extent = inputImage.extent;
        CIImage *mapped = [self.falseColorKernel applyWithExtent:extent arguments:@[inputImage]];
        if (mapped) falseColor = (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent];
    }

    if (now - self.fpsWindowStart >= 1.0) {
        double fps = (double)self.fpsWindowFrames / (now - self.fpsWindowStart);
        self.fpsWindowFrames = 0;
        self.fpsWindowStart = now;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.captureSession) self.statusLabel.stringValue = [NSString stringWithFormat:@"LIVE · %@ · %u×%u · %.1f fps · кадр #%llu · FourCC 0x%08x", self.selectedDevice.localizedName, dimensions.width, dimensions.height, fps, count, pixelFormat];
        });
    }
    if (falseColor) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.captureSession) return;
            self.latestFalseColor = falseColor;
            for (NSUInteger i = 0; i < self.cells.count; ++i) if (self.cellToolPickers[i].indexOfSelectedItem == 1) self.cellImageLayers[i].contents = falseColor;
        });
    }
}

- (void)checkSignalFreshness:(NSTimer *)timer {
    (void)timer;
    if (!self.captureSession) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (self.lastFrameTime == 0 && now - self.captureStartedAt > 2.0) self.statusLabel.stringValue = [NSString stringWithFormat:@"Нет кадров · %@", self.selectedDevice.localizedName];
    else if (self.lastFrameTime > 0 && now - self.lastFrameTime > 2.0) self.statusLabel.stringValue = [NSString stringWithFormat:@"Сигнал потерян · %@", self.selectedDevice.localizedName];
}

- (void)sessionRuntimeError:(NSNotification *)notification {
    NSError *error = notification.userInfo[AVCaptureSessionErrorKey];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Ошибка видеопотока: %@", error.localizedDescription ?: @"неизвестная ошибка"];
}

- (void)stopPreview {
    [self.signalTimer invalidate];
    self.signalTimer = nil;
    AVCaptureSession *session = self.captureSession;
    self.captureSession = nil;
    if (session) {
        for (AVCaptureOutput *output in session.outputs) if ([output isKindOfClass:AVCaptureVideoDataOutput.class]) [(AVCaptureVideoDataOutput *)output setSampleBufferDelegate:nil queue:NULL];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ if (session.isRunning) [session stopRunning]; });
    }
    for (CALayer *layer in self.cellImageLayers) { [layer.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)]; layer.contents = nil; }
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
