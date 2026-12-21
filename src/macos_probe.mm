#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#include "frame_contract.hpp"
#include "scope_tools.hpp"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <cmath>
#include <vector>

@protocol DITCellInteractionDelegate <NSObject>
- (void)cell:(NSUInteger)index clickedAtPoint:(NSPoint)point;
@end

@interface DITCellView : NSView
@property(nonatomic, weak) id<DITCellInteractionDelegate> interactionDelegate;
@property(nonatomic) NSUInteger cellIndex;
@end
@implementation DITCellView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)mouseDown:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    [self.interactionDelegate cell:self.cellIndex clickedAtPoint:point];
}
@end

@interface DeviceListDelegate : NSObject <NSApplicationDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, DITCellInteractionDelegate>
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
@property(nonatomic, strong) NSMutableArray<DITCellView *> *clickSurfaces;
@property(nonatomic, strong) NSMutableArray<NSPopUpButton *> *cellToolPickers;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *cellModes;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *cellZoomEnabled;
@property(nonatomic, strong) NSMutableArray<NSValue *> *cellZoomAnchors;
@property(nonatomic, copy) NSArray<NSNumber *> *captureCellModes;
@property(nonatomic, copy) NSArray<NSNumber *> *captureZoomEnabled;
@property(nonatomic, copy) NSArray<NSValue *> *captureZoomAnchors;
@property(nonatomic, strong) NSMutableArray<CALayer *> *cellImageLayers;
@property(nonatomic, strong) NSMutableArray *latestMagnifierImages;
@property(nonatomic, strong) id latestSkinTone;
@property(nonatomic, strong) id latestSaturation;
@property(nonatomic, strong) id latestVectorscope;
@property(nonatomic, strong) id latestParade;
@property(nonatomic, strong) CIColorKernel *skinToneKernel;
@property(nonatomic, strong) CIColorKernel *saturationKernel;
@property(nonatomic, strong) CIContext *ciContext;
@property(nonatomic, strong) CIColorKernel *falseColorKernel;
@property(nonatomic, strong) id latestFalseColor;
@property(nonatomic, strong) NSTimer *signalTimer;
@property(nonatomic) NSInteger rotationDegrees;
@property(nonatomic) uint8_t activeToolMask;
@property(nonatomic) uint32_t lastFrameWidth;
@property(nonatomic) uint32_t lastFrameHeight;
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
- (void)refreshActiveToolMask;
- (void)syncCaptureCellState;
- (id)imageFromRGBABytes:(const std::vector<uint8_t>&)pixels width:(uint32_t)width height:(uint32_t)height;
@end

@implementation DeviceListDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.cells = [NSMutableArray array];
    self.clickSurfaces = [NSMutableArray array];
    self.cellToolPickers = [NSMutableArray array];
    self.cellModes = [NSMutableArray arrayWithObjects:@0, @0, @0, @0, @0, @0, nil];
    self.cellZoomEnabled = [NSMutableArray arrayWithObjects:@NO, @NO, @NO, @NO, @NO, @NO, nil];
    self.cellZoomAnchors = [NSMutableArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(0.5, 0.5)], [NSValue valueWithPoint:NSMakePoint(0.5, 0.5)], [NSValue valueWithPoint:NSMakePoint(0.5, 0.5)], [NSValue valueWithPoint:NSMakePoint(0.5, 0.5)], [NSValue valueWithPoint:NSMakePoint(0.5, 0.5)], [NSValue valueWithPoint:NSMakePoint(0.5, 0.5)], nil];
    self.latestMagnifierImages = [NSMutableArray arrayWithObjects:[NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], nil];
    self.cellImageLayers = [NSMutableArray array];
    self.ciContext = [CIContext contextWithOptions:@{
        kCIContextWorkingColorSpace: [NSNull null],
        kCIContextOutputColorSpace: [NSNull null]
    }];
    NSString *kernelSource = @"kernel vec4 exposureFalseColor(__sample s) { float y = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)); vec3 p=vec3(0.55,0.0,0.75), b=vec3(0.0,0.15,0.90), c=vec3(0.0,0.75,0.90), g=vec3(0.0,0.65,0.20), n=vec3(0.5), yl=vec3(0.95,0.90,0.05), o=vec3(1.0,0.45,0.0), r=vec3(0.95,0.02,0.02), m=vec3(1.0,0.0,1.0); vec3 v; if(y<0.04) v=mix(p,b,smoothstep(0.0,0.04,y)); else if(y<0.16) v=mix(b,c,smoothstep(0.04,0.16,y)); else if(y<0.36) v=mix(c,g,smoothstep(0.16,0.36,y)); else if(y<0.50) v=mix(g,n,smoothstep(0.36,0.50,y)); else if(y<0.66) v=mix(n,yl,smoothstep(0.50,0.66,y)); else if(y<0.82) v=mix(yl,o,smoothstep(0.66,0.82,y)); else if(y<0.94) v=mix(o,r,smoothstep(0.82,0.94,y)); else v=mix(r,m,smoothstep(0.94,1.0,y)); return vec4(v,s.a); }";
    self.falseColorKernel = [CIColorKernel kernelWithString:kernelSource];
    NSString *skinKernel = @"kernel vec4 skinTone(__sample s) { vec3 c=s.rgb; float hi=max(max(c.r,c.g),c.b), lo=min(min(c.r,c.g),c.b), d=hi-lo; float sat=hi>0.00001 ? d/hi : 0.0; float hue=0.0; if(d>=0.00001) { if(hi==c.r) hue=60.0*mod((c.g-c.b)/d,6.0); else if(hi==c.g) hue=60.0*((c.b-c.r)/d+2.0); else hue=60.0*((c.r-c.g)/d+4.0); } float delta=hue-19.0; if(delta>180.0) delta-=360.0; else if(delta< -180.0) delta+=360.0; float y=dot(c,vec3(0.2126,0.7152,0.0722)); if(y<0.10 || y>0.80 || sat<0.08 || delta< -10.0 || delta>10.0) return vec4(c,s.a); vec3 mark=delta< -3.0 ? vec3(1.0,0.0,1.0) : (delta>3.0 ? vec3(0.0,1.0,0.0) : vec3(1.0,1.0,0.0)); return vec4(mark,s.a); }";
    self.skinToneKernel = [CIColorKernel kernelWithString:skinKernel];
    NSString *saturationKernel = @"kernel vec4 saturationMap(__sample s) { vec3 c=max(s.rgb,vec3(0.0)); vec3 low=c*12.92; vec3 high=1.055*pow(c,vec3(1.0/2.4))-0.055; vec3 srgb=mix(low,high,step(vec3(0.0031308),c)); float maximum=max(max(srgb.r,srgb.g),srgb.b), minimum=min(min(srgb.r,srgb.g),srgb.b); float sat=maximum>0.00001 ? (maximum-minimum)/maximum : 0.0; float y=dot(srgb,vec3(0.2126,0.7152,0.0722)); float t=clamp(sat,0.0,1.0); float green=0.5; vec3 c0=vec3(0.02,0.02,0.05), c1=vec3(0.05,0.10,0.85), c2=vec3(0.0,0.75,0.95), c3=vec3(0.05,0.85,0.25), c4=vec3(0.95,0.90,0.05), c5=vec3(1.0,0.45,0.0), c6=vec3(0.95,0.02,0.02); vec3 mapped; if(t<=green) { float u=t/green; if(u<0.35) mapped=mix(c0,c1,u/0.35); else if(u<0.70) mapped=mix(c1,c2,(u-0.35)/0.35); else mapped=mix(c2,c3,(u-0.70)/0.30); } else { float v=(t-green)/(1.0-green); if(v<0.35) mapped=mix(c3,c4,v/0.35); else if(v<0.70) mapped=mix(c4,c5,(v-0.35)/0.35); else mapped=mix(c5,c6,(v-0.70)/0.30); } vec3 display=(y<0.10 || y>0.80) ? vec3(0.0) : mapped; vec3 outLow=display/12.92; vec3 outHigh=pow((display+0.055)/1.055,vec3(2.4)); vec3 outLinear=mix(outLow,outHigh,step(vec3(0.04045),display)); return vec4(outLinear,s.a); }";
    self.saturationKernel = [CIColorKernel kernelWithString:saturationKernel];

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
    [self.clickSurfaces removeAllObjects];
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
            [tool addItemsWithTitles:@[@"Live preview", @"False color", @"Skin tone", @"Лупа 2×", @"Saturation map", @"Vectorscope", @"RGB parade"]];
            [tool selectItemAtIndex:self.cellModes[index].integerValue];
            tool.tag = (NSInteger)index;
            tool.target = self;
            tool.action = @selector(cellToolChanged:);
            tool.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
            [cell addSubview:tool];
            DITCellView *clickSurface = [[DITCellView alloc] initWithFrame:NSMakeRect(0, 0, 300, 191)];
            clickSurface.interactionDelegate = self;
            clickSurface.cellIndex = index;
            clickSurface.wantsLayer = YES;
            clickSurface.layer.backgroundColor = NSColor.clearColor.CGColor;
            clickSurface.layer.opaque = NO;
            clickSurface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [cell addSubview:clickSurface];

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
            [self.clickSurfaces addObject:clickSurface];
            [self.cellImageLayers addObject:imageLayer];
        }
    }
    [self layoutCells];
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
    [self refreshActiveToolMask];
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
        self.clickSurfaces[index].frame = NSMakeRect(0, 0, width, height - 29);
    }
}

- (void)cellToolChanged:(NSPopUpButton *)sender {
    NSUInteger index = (NSUInteger)sender.tag;
    if (index < self.cellModes.count) self.cellModes[index] = @(sender.indexOfSelectedItem);
    [self updateCell:index];
    [self refreshActiveToolMask];
}

- (void)refreshActiveToolMask {
    uint8_t mask = 0;
    for (NSPopUpButton *picker in self.cellToolPickers) {
        switch (picker.indexOfSelectedItem) {
            case 1: mask |= 1; break;
            case 2: mask |= 2; break;
            case 3: mask |= 4; break;
            case 4: mask |= 8; break;
            case 5: mask |= 16; break;
            case 6: mask |= 32; break;
            default: break;
        }
    }
    self.activeToolMask = mask;
    [self syncCaptureCellState];
}

- (void)syncCaptureCellState {
    self.captureCellModes = [self.cellModes copy];
    self.captureZoomEnabled = [self.cellZoomEnabled copy];
    self.captureZoomAnchors = [self.cellZoomAnchors copy];
}

- (id)imageFromRGBABytes:(const std::vector<uint8_t>&)pixels width:(uint32_t)width height:(uint32_t)height {
    if (pixels.empty() || width == 0 || height == 0) return nil;
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, pixels.data(), static_cast<CFIndex>(pixels.size()));
    CGDataProviderRef provider = data ? CGDataProviderCreateWithCFData(data) : nullptr;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    id result = nil;
    if (provider && colorSpace) {
        const CGBitmapInfo bitmapInfo = static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Big) |
            static_cast<CGBitmapInfo>(kCGImageAlphaLast);
        CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, colorSpace,
            bitmapInfo, provider, nullptr, false, kCGRenderingIntentDefault);
        if (image) result = (__bridge_transfer id)image;
    }
    if (colorSpace) CGColorSpaceRelease(colorSpace);
    if (provider) CGDataProviderRelease(provider);
    if (data) CFRelease(data);
    return result;
}

- (void)cell:(NSUInteger)index clickedAtPoint:(NSPoint)point {
    if (index >= self.cells.count || self.cellToolPickers[index].indexOfSelectedItem != 3) return;
    CALayer *image = self.cellImageLayers[index];
    auto anchor = dit::source_anchor_from_aspect_fit(
        {point.x, point.y}, {0.0, 0.0, NSWidth(image.frame), NSHeight(image.frame)},
        self.lastFrameWidth, self.lastFrameHeight,
        {static_cast<std::uint8_t>((self.rotationDegrees / 90) % 4)});
    if (!anchor) return;
    NSPoint sourceAnchor = NSMakePoint(anchor->x, anchor->y);
    self.cellZoomAnchors[index] = [NSValue valueWithPoint:sourceAnchor];
    self.cellZoomEnabled[index] = @(!self.cellZoomEnabled[index].boolValue);
    [self syncCaptureCellState];
    self.statusLabel.stringValue = self.cellZoomEnabled[index].boolValue
        ? [NSString stringWithFormat:@"Лупа 2× · ячейка %lu · точка %.3f, %.3f", (unsigned long)(index + 1), sourceAnchor.x, sourceAnchor.y]
        : [NSString stringWithFormat:@"Лупа выключена · ячейка %lu", (unsigned long)(index + 1)];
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
    } else if (self.cellToolPickers[index].indexOfSelectedItem == 1) {
        layer.contents = self.latestFalseColor;
    } else if (self.cellToolPickers[index].indexOfSelectedItem == 2) {
        layer.contents = self.latestSkinTone;
    } else if (self.cellToolPickers[index].indexOfSelectedItem == 3) {
        id image = self.latestMagnifierImages[index];
        layer.contents = image == [NSNull null] ? nil : image;
    } else if (self.cellToolPickers[index].indexOfSelectedItem == 4) {
        layer.contents = self.latestSaturation;
    } else if (self.cellToolPickers[index].indexOfSelectedItem == 5) {
        layer.contents = self.latestVectorscope;
    } else {
        layer.contents = self.latestParade;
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
    self.latestSkinTone = nil;
    self.latestSaturation = nil;
    self.latestVectorscope = nil;
    self.latestParade = nil;
    for (NSUInteger i = 0; i < self.latestMagnifierImages.count; ++i) self.latestMagnifierImages[i] = [NSNull null];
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
    self.lastFrameWidth = dimensions.width;
    self.lastFrameHeight = dimensions.height;

    id falseColor = nil;
    id skinTone = nil;
    id saturation = nil;
    id vectorscope = nil;
    id parade = nil;
    NSMutableArray *magnifierResults = [NSMutableArray arrayWithObjects:[NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], nil];
    uint8_t activeMask = self.activeToolMask;
    NSArray<NSNumber *> *modes = self.captureCellModes;
    NSArray<NSNumber *> *zoomEnabled = self.captureZoomEnabled;
    NSArray<NSValue *> *zoomAnchors = self.captureZoomAnchors;
    BOOL needsImageProcessing = (activeMask != 0);
    BOOL processedImageTools = needsImageProcessing && now - self.lastFalseColorUpdate >= 0.1 && pixelBuffer;
    if (processedImageTools) {
        self.lastFalseColorUpdate = now;
        CIImage *sourceImage = [CIImage imageWithCVPixelBuffer:pixelBuffer];
        CIImage *inputImage = sourceImage;
        NSInteger rotation = self.rotationDegrees;
        if (rotation == 90) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationRight];
        else if (rotation == 180) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationDown];
        else if (rotation == 270) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationLeft];
        CGRect extent = inputImage.extent;
        if ((activeMask & 1) && self.falseColorKernel) {
            CIImage *mapped = [self.falseColorKernel applyWithExtent:extent arguments:@[inputImage]];
            if (mapped) falseColor = (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent];
        }
        if ((activeMask & 2) && self.skinToneKernel) {
            CIImage *mapped = [self.skinToneKernel applyWithExtent:extent arguments:@[inputImage]];
            if (mapped) skinTone = (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent];
        }
        if ((activeMask & 8) && self.saturationKernel) {
            CIImage *mapped = [self.saturationKernel applyWithExtent:extent arguments:@[inputImage]];
            if (mapped) saturation = (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent];
        }
        if (activeMask & (16 | 32)) {
            CGRect sourceExtent = inputImage.extent;
            CGFloat sourceWidth = CGRectGetWidth(sourceExtent), sourceHeight = CGRectGetHeight(sourceExtent);
            CGFloat scale = MIN(1.0, 256.0 / MAX(sourceWidth, sourceHeight));
            uint32_t scopeWidth = (uint32_t)MAX(1.0, std::round(sourceWidth * scale));
            uint32_t scopeHeight = (uint32_t)MAX(1.0, std::round(sourceHeight * scale));
            uint32_t rowBytes = scopeWidth * 4;
            std::vector<uint8_t> scopeSource(static_cast<size_t>(rowBytes) * scopeHeight);
            CGFloat sx = scopeWidth / sourceWidth, sy = scopeHeight / sourceHeight;
            CIImage *small = [inputImage imageByApplyingTransform:CGAffineTransformMakeScale(sx, sy)];
            CGRect smallBounds = CGRectMake(CGRectGetMinX(small.extent), CGRectGetMinY(small.extent), scopeWidth, scopeHeight);
            [self.ciContext render:small toBitmap:scopeSource.data() rowBytes:rowBytes bounds:smallBounds format:kCIFormatBGRA8 colorSpace:nil];
            if (activeMask & 16) {
                auto pixels = dit::build_vectorscope(scopeSource, scopeWidth, scopeHeight, rowBytes, 19.0f);
                vectorscope = [self imageFromRGBABytes:pixels width:dit::vectorscope_size height:dit::vectorscope_size];
            }
            if (activeMask & 32) {
                auto pixels = dit::build_rgb_parade(scopeSource, scopeWidth, scopeHeight, rowBytes, 2.2f);
                parade = [self imageFromRGBABytes:pixels width:dit::parade_width height:dit::parade_height];
            }
        }
        if (activeMask & 4) {
            CGFloat width = CGRectGetWidth(extent), height = CGRectGetHeight(extent);
            for (NSUInteger i = 0; i < MIN((NSUInteger)6, modes.count); ++i) {
                if (modes[i].integerValue != 3) continue;
                CIImage *magnified = inputImage;
                if (zoomEnabled.count > i && zoomEnabled[i].boolValue && zoomAnchors.count > i) {
                    NSPoint sourceAnchor = zoomAnchors[i].pointValue;
                    dit::Rect2 normalizedCrop = dit::centered_zoom_crop(
                        {sourceAnchor.x, sourceAnchor.y},
                        {static_cast<std::uint8_t>((rotation / 90) % 4)});
                    CGRect crop = CGRectMake(CGRectGetMinX(extent) + normalizedCrop.x * width,
                        CGRectGetMinY(extent) + normalizedCrop.y * height,
                        normalizedCrop.width * width, normalizedCrop.height * height);
                    magnified = [inputImage imageByCroppingToRect:crop];
                }
                CGImageRef rendered = [self.ciContext createCGImage:magnified fromRect:magnified.extent];
                if (rendered) magnifierResults[i] = (__bridge_transfer id)rendered;
            }
        }
    }

    if (now - self.fpsWindowStart >= 1.0) {
        double fps = (double)self.fpsWindowFrames / (now - self.fpsWindowStart);
        self.fpsWindowFrames = 0;
        self.fpsWindowStart = now;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.captureSession) self.statusLabel.stringValue = [NSString stringWithFormat:@"LIVE · %@ · %u×%u · %.1f fps · кадр #%llu · FourCC 0x%08x", self.selectedDevice.localizedName, dimensions.width, dimensions.height, fps, count, pixelFormat];
        });
    }
    if (falseColor || skinTone || saturation || vectorscope || parade || ((activeMask & 4) && processedImageTools)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.captureSession) return;
            if (falseColor) self.latestFalseColor = falseColor;
            if (skinTone) self.latestSkinTone = skinTone;
            if (saturation) self.latestSaturation = saturation;
            if (vectorscope) self.latestVectorscope = vectorscope;
            if (parade) self.latestParade = parade;
            for (NSUInteger i = 0; i < self.cells.count; ++i) {
                NSInteger mode = self.cellToolPickers[i].indexOfSelectedItem;
                if (mode == 1 && falseColor) self.cellImageLayers[i].contents = falseColor;
                else if (mode == 2 && skinTone) self.cellImageLayers[i].contents = skinTone;
                else if (mode == 3 && i < magnifierResults.count && magnifierResults[i] != [NSNull null]) {
                    self.latestMagnifierImages[i] = magnifierResults[i];
                    self.cellImageLayers[i].contents = magnifierResults[i];
                }
                else if (mode == 4 && saturation) self.cellImageLayers[i].contents = saturation;
                else if (mode == 5 && vectorscope) self.cellImageLayers[i].contents = vectorscope;
                else if (mode == 6 && parade) self.cellImageLayers[i].contents = parade;
            }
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
