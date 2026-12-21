#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#include "frame_contract.hpp"
#include "lut_cube.hpp"
#include "scope_tools.hpp"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cmath>
#include <utility>
#include <vector>

@protocol DITCellInteractionDelegate <NSObject>
- (void)cell:(NSUInteger)index clickedAtPoint:(NSPoint)point;
- (void)cell:(NSUInteger)index pressBeganAtPoint:(NSPoint)point;
- (void)cellPressEnded:(NSUInteger)index;
- (void)cell:(NSUInteger)index doubleClickedAt:(NSPoint)point;
- (void)cell:(NSUInteger)index zoomWheel:(CGFloat)delta at:(NSPoint)point;
- (void)cell:(NSUInteger)index panBy:(NSPoint)delta;
- (NSMenu *)cell:(NSUInteger)index toolMenuForEvent:(NSEvent *)event;
- (void)cell:(NSUInteger)sourceIndex draggedTo:(NSUInteger)destinationIndex;
- (BOOL)cell:(NSUInteger)index dropReferenceURL:(NSURL *)url;
@end

@interface DITCellView : NSView <NSDraggingDestination>
@property(nonatomic, weak) id<DITCellInteractionDelegate> interactionDelegate;
@property(nonatomic) NSUInteger cellIndex;
@property(nonatomic) NSTimeInterval lastClickTime;
@property(nonatomic) NSPoint lastClickPoint;
@end
@implementation DITCellView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    return self;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPasteboard *pasteboard = sender.draggingPasteboard;
    if (![pasteboard availableTypeFromArray:@[NSPasteboardTypeFileURL]]) return NSDragOperationNone;
    NSURL *url = [NSURL URLFromPasteboard:pasteboard];
    return (url && url.isFileURL) ? NSDragOperationCopy : NSDragOperationNone;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSURL *url = [NSURL URLFromPasteboard:sender.draggingPasteboard];
    if (!url || !url.isFileURL) return NO;
    return [self.interactionDelegate cell:self.cellIndex dropReferenceURL:url];
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)mouseDown:(NSEvent *)event {
    NSPoint start = event.locationInWindow;
    NSPoint point = [self convertPoint:start fromView:nil];
    [self.interactionDelegate cell:self.cellIndex pressBeganAtPoint:point];
    BOOL dragged = NO;
    NSEvent *next = event;
    while (next.type != NSEventTypeLeftMouseUp) {
        next = [self.window nextEventMatchingMask:(NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp)
            untilDate:NSDate.distantFuture inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (!next) break;
        CGFloat dx = next.locationInWindow.x - start.x, dy = next.locationInWindow.y - start.y;
        if (dx * dx + dy * dy > 25.0) dragged = YES;
    }
    [self.interactionDelegate cellPressEnded:self.cellIndex];
    if (dragged && next) {
        self.lastClickTime = 0;
        NSView *hit = [self.window.contentView hitTest:next.locationInWindow];
        if ([hit isKindOfClass:DITCellView.class])
            [self.interactionDelegate cell:self.cellIndex draggedTo:((DITCellView *)hit).cellIndex];
        return;
    }
    NSTimeInterval elapsed = event.timestamp - self.lastClickTime;
    CGFloat dx = start.x - self.lastClickPoint.x, dy = start.y - self.lastClickPoint.y;
    BOOL isDoubleClick = event.clickCount >= 2 && self.lastClickTime > 0 &&
        elapsed >= 0 && elapsed <= [NSEvent doubleClickInterval] && dx * dx + dy * dy <= 36.0;
    if (isDoubleClick) {
        self.lastClickTime = 0;
        [self.interactionDelegate cell:self.cellIndex doubleClickedAt:point];
    } else {
        self.lastClickTime = event.timestamp;
        self.lastClickPoint = start;
        [self.interactionDelegate cell:self.cellIndex clickedAtPoint:point];
    }
}
- (void)scrollWheel:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    [self.interactionDelegate cell:self.cellIndex zoomWheel:event.scrollingDeltaY at:point];
}
- (void)otherMouseDown:(NSEvent *)event {
    if (event.buttonNumber != 2) return;
    NSPoint previous = event.locationInWindow;
    NSEvent *next = event;
    while (next.type != NSEventTypeOtherMouseUp) {
        next = [self.window nextEventMatchingMask:(NSEventMaskOtherMouseDragged | NSEventMaskOtherMouseUp)
            untilDate:NSDate.distantFuture inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (!next) break;
        if (next.type == NSEventTypeOtherMouseDragged) {
            NSPoint delta = NSMakePoint(next.locationInWindow.x - previous.x, next.locationInWindow.y - previous.y);
            [self.interactionDelegate cell:self.cellIndex panBy:delta];
            previous = next.locationInWindow;
        }
    }
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    return [self.interactionDelegate cell:self.cellIndex toolMenuForEvent:event];
}
@end

@interface DeviceListDelegate : NSObject <NSApplicationDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, DITCellInteractionDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) AVCaptureDeviceDiscoverySession *discovery;
@property(nonatomic, strong) id connectionObserver;
@property(nonatomic, strong) NSPopUpButton *devicePicker;
@property(nonatomic, strong) NSPopUpButton *layoutPicker;
@property(nonatomic, strong) NSButton *flipLayoutButton;
@property(nonatomic, strong) NSButton *loadLutButton;
@property(nonatomic, strong) NSButton *lutToggleButton;
@property(nonatomic, strong) NSButton *clearLutButton;
@property(nonatomic, strong) NSButton *rangeModeButton;
@property(nonatomic, strong) NSPopUpButton *rotationPicker;
@property(nonatomic, strong) AVCaptureDevice *selectedDevice;
@property(nonatomic, strong) AVCaptureSession *captureSession;
@property(nonatomic, strong) NSView *gridContainer;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSTimer *deviceRefreshTimer;
@property(nonatomic, strong) NSMutableArray<NSView *> *cells;
@property(nonatomic, strong) NSMutableArray<DITCellView *> *clickSurfaces;
@property(nonatomic, strong) NSMutableArray<CATextLayer *> *cellLabels;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *cellModes;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *cellZoomEnabled;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary<NSString *, NSNumber *> *> *cellToolSettings;
@property(nonatomic, strong) NSWindow *toolSettingsWindow;
@property(nonatomic) NSUInteger toolSettingsCellIndex;
@property(nonatomic) NSInteger toolSettingsMode;
@property(nonatomic, strong) NSMutableArray<NSButton *> *cellSettingsButtons;
@property(nonatomic, strong) NSMutableArray *cellReferenceImages;
@property(nonatomic, strong) NSMutableArray *cellReferenceKeys;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *referenceLibrary;
@property(nonatomic, strong) NSPopover *referenceLibraryPopover;
@property(nonatomic) NSUInteger referenceLibraryCellIndex;
@property(nonatomic, strong) NSImage *heldReferenceImage;
@property(nonatomic) uint64_t feedGeneration;
@property(nonatomic, strong) dispatch_queue_t renderQueue;
@property(nonatomic, strong) NSMutableArray<NSArray<NSButton *> *> *cellReferenceButtons;
@property(nonatomic, strong) NSMutableArray<CATextLayer *> *cellReferenceHints;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *pendingReferenceCaptures;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *cellZoomScales;
@property(nonatomic, strong) NSMutableArray<NSValue *> *cellZoomOffsets;
@property(nonatomic, strong) NSMutableArray<NSValue *> *cellZoomBaseCenters;
@property(nonatomic, strong) NSMutableArray<CATextLayer *> *cellZoomIcons;
@property(nonatomic, copy) NSArray<NSNumber *> *captureCellModes;
@property(nonatomic, copy) NSArray<NSDictionary<NSString *, NSNumber *> *> *captureCellSettings;
@property(nonatomic, strong) NSMutableArray<CALayer *> *cellImageLayers;
@property(nonatomic, strong) NSMutableArray *latestCellParades;
@property(nonatomic, strong) NSMutableArray *latestCellVectorscopes;
@property(nonatomic, strong) NSMutableArray *latestCellFalseColors;
@property(nonatomic, strong) NSMutableArray *latestCellSkinTones;
@property(nonatomic, strong) NSMutableArray *latestCellSaturations;
@property(nonatomic, strong) id latestVectorscope;
@property(nonatomic, strong) id latestParade;
@property(nonatomic, strong) id latestLutPreview;
@property(nonatomic, strong) NSData *lutData;
@property(nonatomic, strong) CIVector *lutDomainMin;
@property(nonatomic, strong) CIVector *lutDomainMax;
@property(nonatomic) uint32_t lutDimension;
@property(nonatomic) BOOL lutEnabled;
@property(nonatomic) BOOL videoRangeEnabled;
@property(nonatomic) uint64_t lutGeneration;
@property(nonatomic) NSInteger layoutColumns;
@property(nonatomic) NSInteger layoutRows;
@property(nonatomic, strong) CIColorKernel *lutDomainKernel;
@property(nonatomic, strong) CIColorKernel *videoRangeKernel;
@property(nonatomic, strong) CIColorKernel *skinToneKernel;
@property(nonatomic, strong) CIColorKernel *saturationKernel;
@property(nonatomic, strong) CIContext *ciContext;
@property(nonatomic, strong) CIColorKernel *falseColorKernel;
@property(nonatomic, strong) NSTimer *signalTimer;
@property(nonatomic) NSInteger rotationDegrees;
@property(nonatomic) uint8_t activeToolMask;
@property(nonatomic) uint32_t lastFrameWidth;
@property(nonatomic) uint32_t lastFrameHeight;
@property(nonatomic) CFAbsoluteTime lastFrameTime;
@property(nonatomic) CFAbsoluteTime captureStartedAt;
@property(nonatomic) CFAbsoluteTime lastScopeUpdate;
- (void)refreshDevices;
- (void)startPreview;
- (void)stopPreview;
- (void)buildGrid;
- (void)updateCell:(NSUInteger)index;
- (void)layoutCells;
- (void)flipLayout:(id)sender;
- (void)layoutCellLabel:(NSUInteger)index;
- (void)refreshActiveToolMask;
- (void)syncCaptureCellState;
- (id)imageFromRGBABytes:(const std::vector<uint8_t>&)pixels width:(uint32_t)width height:(uint32_t)height;
- (void)loadLut:(id)sender;
- (void)toggleLut:(id)sender;
- (void)clearLut:(id)sender;
- (void)toggleRangeMode:(id)sender;
- (void)showToolSettings:(NSMenuItem *)sender;
- (void)openCellToolSettings:(NSButton *)sender;
- (void)openToolSettingsForCell:(NSUInteger)index;
- (void)closeToolSettings;
- (void)toolSettingChanged:(NSSlider *)sender;
- (void)updateCellSettingsButton:(NSUInteger)index;
- (void)updateCellReferenceControls:(NSUInteger)index;
- (BOOL)referenceAspectForCell:(NSUInteger)index width:(CGFloat *)outWidth height:(CGFloat *)outHeight;
- (void)showReferenceError:(NSString *)message;
- (void)addReferenceToLibrary:(NSImage *)image name:(NSString *)name key:(NSString *)key;
- (void)showReferenceLibraryButton:(NSButton *)sender;
- (void)showReferenceLibraryForCell:(NSUInteger)index relativeToRect:(NSRect)rect ofView:(NSView *)view preferredEdge:(NSRectEdge)edge;
- (void)selectReferenceFromLibraryButton:(NSButton *)sender;
- (void)applyReferenceLibraryEntry:(NSDictionary *)entry toCell:(NSUInteger)index;
- (void)deleteCurrentReferenceButton:(NSButton *)sender;
- (void)deleteCurrentReferenceMenu:(NSMenuItem *)sender;
- (void)deleteCurrentReferenceForCell:(NSUInteger)index;
- (void)finishDeleteCurrentReferenceForCell:(NSUInteger)index libraryIndex:(NSInteger)libraryIndex key:(NSString *)key;
- (void)openReferenceForCell:(NSUInteger)index;
- (BOOL)loadReferenceURL:(NSURL *)url forCell:(NSUInteger)index;
- (void)captureReferenceForCell:(NSUInteger)index;
- (void)clearReferenceForCell:(NSUInteger)index;
- (void)openReferenceButton:(NSButton *)sender;
- (void)captureReferenceButton:(NSButton *)sender;
- (void)clearReferenceButton:(NSButton *)sender;
- (void)openReferenceMenu:(NSMenuItem *)sender;
- (void)captureReferenceMenu:(NSMenuItem *)sender;
- (void)clearReferenceMenu:(NSMenuItem *)sender;
- (CIImage *)ciImageForReferenceImage:(NSImage *)image;
- (void)renderInputImage:(CIImage *)sourceImage applyRangeAndLut:(BOOL)applyRangeAndLut allowCapture:(BOOL)allowCapture forceScopes:(BOOL)forceScopes;
- (void)beginReferenceFeedForCell:(NSUInteger)index;
- (void)endReferenceFeed;
- (void)resetLatestCellImages;
@end

static NSArray<NSString *> *DITToolTitles(void) {
    return @[@"Live preview", @"False color", @"Skin tone", @"Saturation map", @"Vectorscope", @"RGB parade", @"Референс"];
}

static NSButton *DITMakeReferenceButton(NSString *symbol, NSString *fallbackTitle, NSString *tooltip,
    id target, SEL action, NSInteger tag) {
    NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 26, 22)];
    button.bordered = NO;
    button.controlSize = NSControlSizeSmall;
    button.target = target;
    button.action = action;
    button.tag = tag;
    button.toolTip = tooltip;
    button.wantsLayer = YES;
    button.layer.backgroundColor = [NSColor colorWithWhite:0.02 alpha:0.72].CGColor;
    button.layer.cornerRadius = 5.0;
    button.layer.borderWidth = 0.5;
    button.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.35].CGColor;
    button.layer.masksToBounds = YES;
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip];
    if (image) {
        button.image = image;
        button.imagePosition = NSImageOnly;
        button.imageScaling = NSImageScaleProportionallyDown;
        button.contentTintColor = NSColor.whiteColor;
    } else {
        button.attributedTitle = [[NSAttributedString alloc] initWithString:fallbackTitle attributes:@{
            NSForegroundColorAttributeName: NSColor.whiteColor,
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium]
        }];
    }
    button.hidden = YES;
    return button;
}

static NSImage *DITReferenceThumbnail(NSImage *image, NSSize size) {
    if (!image || size.width <= 0 || size.height <= 0) return nil;
    const CGFloat backingScale = 2.0;
    const NSInteger pixelsWide = (NSInteger)std::lround(size.width * backingScale);
    const NSInteger pixelsHigh = (NSInteger)std::lround(size.height * backingScale);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pixelsWide pixelsHigh:pixelsHigh
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    if (!rep) return nil;
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!context) return nil;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:context];
    [[NSColor colorWithWhite:0.08 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0, 0, pixelsWide, pixelsHigh));
    NSSize source = image.size;
    if (source.width > 0 && source.height > 0) {
        const CGFloat scale = MIN((CGFloat)pixelsWide / source.width, (CGFloat)pixelsHigh / source.height);
        const NSSize drawn = NSMakeSize(source.width * scale, source.height * scale);
        const NSRect destination = NSMakeRect(((CGFloat)pixelsWide - drawn.width) * 0.5,
            ((CGFloat)pixelsHigh - drawn.height) * 0.5, drawn.width, drawn.height);
        [image drawInRect:destination fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    }
    [NSGraphicsContext restoreGraphicsState];
    NSImage *thumbnail = [[NSImage alloc] initWithSize:size];
    [thumbnail addRepresentation:rep];
    return thumbnail;
}

@interface DITFlippedView : NSView
@end
@implementation DITFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface DITReferenceRowButton : NSButton
@end
@implementation DITReferenceRowButton
- (NSView *)hitTest:(NSPoint)point {
    return NSPointInRect(point, self.frame) ? self : nil;
}
@end

@implementation DeviceListDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.cells = [NSMutableArray array];
    self.clickSurfaces = [NSMutableArray array];
    self.cellLabels = [NSMutableArray array];
    self.cellSettingsButtons = [NSMutableArray array];
    self.cellModes = [NSMutableArray arrayWithObjects:@0, @0, @0, @0, @0, @0, @0, @0, @0, nil];
    self.cellReferenceImages = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, nil];
    self.cellReferenceKeys = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, nil];
    self.cellReferenceButtons = [NSMutableArray array];
    self.cellReferenceHints = [NSMutableArray array];
    self.referenceLibrary = [NSMutableArray array];
    self.renderQueue = dispatch_queue_create("studio.dit.frames", DISPATCH_QUEUE_SERIAL);
    self.pendingReferenceCaptures = [NSMutableSet set];
    self.cellZoomEnabled = [NSMutableArray arrayWithObjects:@NO, @NO, @NO, @NO, @NO, @NO, @NO, @NO, @NO, nil];
    self.latestCellVectorscopes = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, nil];
    self.latestCellFalseColors = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, nil];
    self.latestCellSkinTones = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, nil];
    self.latestCellSaturations = [NSMutableArray arrayWithObjects:NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, NSNull.null, nil];
    self.cellToolSettings = [NSMutableArray array];
    for (NSUInteger i = 0; i < 9; ++i) [self.cellToolSettings addObject:[@{
        @"skinHue": @19.0, @"skinMagenta": @10.0, @"skinGreen": @10.0,
        @"skinTolerance": @3.0, @"skinSatMin": @0.08, @"lumaLow": @0.10, @"lumaHigh": @0.80,
        @"paradeGamma": @3.0, @"paradeGridBrightness": @0.59, @"paradeDataBrightness": @2.0,
        @"scopeGridBrightness": @0.43, @"scopeDataBrightness": @2.0,
        @"scopeZoom": @1.0, @"greenPosition": @0.50,
        @"rangeLow": @0.0, @"rangeHigh": @1.0, @"gamma": @1.0
    } mutableCopy]];
    self.cellZoomScales = [NSMutableArray arrayWithObjects:@2.0, @2.0, @2.0, @2.0, @2.0, @2.0, @2.0, @2.0, @2.0, nil];
    self.cellZoomOffsets = [NSMutableArray arrayWithObjects:[NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], nil];
    self.cellZoomBaseCenters = [NSMutableArray arrayWithObjects:[NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], [NSValue valueWithPoint:NSZeroPoint], nil];
    self.cellZoomIcons = [NSMutableArray array];
    self.cellImageLayers = [NSMutableArray array];
    self.latestCellParades = [NSMutableArray arrayWithObjects:[NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], [NSNull null], nil];
    self.ciContext = [CIContext contextWithOptions:@{
        kCIContextWorkingColorSpace: [NSNull null],
        kCIContextOutputColorSpace: [NSNull null]
    }];
    NSString *kernelSource = @"kernel vec4 exposureFalseColor(__sample s) { float y = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)); vec3 p=vec3(0.55,0.0,0.75), b=vec3(0.0,0.15,0.90), c=vec3(0.0,0.75,0.90), g=vec3(0.0,0.65,0.20), n=vec3(0.5), yl=vec3(0.95,0.90,0.05), o=vec3(1.0,0.45,0.0), r=vec3(0.95,0.02,0.02), m=vec3(1.0,0.0,1.0); vec3 v; if(y<0.04) v=mix(p,b,smoothstep(0.0,0.04,y)); else if(y<0.16) v=mix(b,c,smoothstep(0.04,0.16,y)); else if(y<0.36) v=mix(c,g,smoothstep(0.16,0.36,y)); else if(y<0.50) v=mix(g,n,smoothstep(0.36,0.50,y)); else if(y<0.66) v=mix(n,yl,smoothstep(0.50,0.66,y)); else if(y<0.82) v=mix(yl,o,smoothstep(0.66,0.82,y)); else if(y<0.94) v=mix(o,r,smoothstep(0.82,0.94,y)); else v=mix(r,m,smoothstep(0.94,1.0,y)); return vec4(v,s.a); }";
    self.falseColorKernel = [CIColorKernel kernelWithString:kernelSource];
    self.lutDomainKernel = [CIColorKernel kernelWithString:@"kernel vec4 normalizeDomain(__sample s, vec3 lo, vec3 hi) { return vec4(clamp((s.rgb-lo)/(hi-lo), vec3(0.0), vec3(1.0)), s.a); }"];
    self.videoRangeKernel = [CIColorKernel kernelWithString:@"kernel vec4 expandVideoRange(__sample s) { return vec4(clamp((s.rgb-vec3(16.0/255.0))*(255.0/219.0), vec3(0.0), vec3(1.0)), s.a); }"];
    NSString *skinKernel = @"kernel vec4 skinTone(__sample s, float hueCenter, float magentaWidth, float greenWidth, float tolerance, float satMin, float lumaLow, float lumaHigh) { vec3 c=s.rgb; float hi=max(max(c.r,c.g),c.b), lo=min(min(c.r,c.g),c.b), d=hi-lo; float sat=hi>0.00001 ? d/hi : 0.0; float hue=0.0; if(d>=0.00001) { if(hi==c.r) hue=60.0*mod((c.g-c.b)/d,6.0); else if(hi==c.g) hue=60.0*((c.b-c.r)/d+2.0); else hue=60.0*((c.r-c.g)/d+4.0); } float delta=hue-hueCenter; if(delta>180.0) delta-=360.0; else if(delta< -180.0) delta+=360.0; float y=dot(c,vec3(0.2126,0.7152,0.0722)); if(y<lumaLow || y>lumaHigh || sat<satMin || delta< -magentaWidth || delta>greenWidth) return vec4(c,s.a); vec3 mark=delta< -tolerance ? vec3(1.0,0.0,1.0) : (delta>tolerance ? vec3(0.0,1.0,0.0) : vec3(1.0,1.0,0.0)); return vec4(mark,s.a); }";
    self.skinToneKernel = [CIColorKernel kernelWithString:skinKernel];
    NSString *saturationKernel = @"kernel vec4 saturationMap(__sample s, float greenStop, float lumaLow, float lumaHigh, float rangeLow, float rangeHigh, float gammaValue) { vec3 c=max(s.rgb,vec3(0.0)); vec3 low=c*12.92; vec3 high=1.055*pow(c,vec3(1.0/2.4))-0.055; vec3 srgb=mix(low,high,step(vec3(0.0031308),c)); float maximum=max(max(srgb.r,srgb.g),srgb.b), minimum=min(min(srgb.r,srgb.g),srgb.b); float sat=maximum>0.00001 ? (maximum-minimum)/maximum : 0.0; float y=dot(srgb,vec3(0.2126,0.7152,0.0722)); float span=max(rangeHigh-rangeLow,0.0001); float t=pow(clamp((sat-rangeLow)/span,0.0,1.0),max(gammaValue,0.0001)); float green=clamp(greenStop,0.05,0.95); vec3 c0=vec3(0.02,0.02,0.05), c1=vec3(0.05,0.10,0.85), c2=vec3(0.0,0.75,0.95), c3=vec3(0.05,0.85,0.25), c4=vec3(0.95,0.90,0.05), c5=vec3(1.0,0.45,0.0), c6=vec3(0.95,0.02,0.02); vec3 mapped; if(t<=green) { float u=t/green; if(u<0.35) mapped=mix(c0,c1,u/0.35); else if(u<0.70) mapped=mix(c1,c2,(u-0.35)/0.35); else mapped=mix(c2,c3,(u-0.70)/0.30); } else { float v=(t-green)/(1.0-green); if(v<0.35) mapped=mix(c3,c4,v/0.35); else if(v<0.70) mapped=mix(c4,c5,(v-0.35)/0.35); else mapped=mix(c5,c6,(v-0.70)/0.30); } vec3 display=(y<lumaLow || y>lumaHigh) ? vec3(0.0) : mapped; vec3 outLow=display/12.92; vec3 outHigh=pow((display+0.055)/1.055,vec3(2.4)); vec3 outLinear=mix(outLow,outHigh,step(vec3(0.04045),display)); return vec4(outLinear,s.a); }";
    self.saturationKernel = [CIColorKernel kernelWithString:saturationKernel];

    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1120, 760)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"DIT Studio — prototype";
    self.window.minSize = NSMakeSize(900, 480);
    [self.window center];
    NSView *content = self.window.contentView;
    CGFloat top = content.bounds.size.height - 44;

    self.devicePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(18, top, 250, 28) pullsDown:NO];
    self.devicePicker.target = self;
    self.devicePicker.action = @selector(deviceSelectionChanged:);
    self.devicePicker.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.devicePicker];

    self.layoutPicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(276, top, 68, 28) pullsDown:NO];
    for (NSString *layout in @[@"1×1", @"1×2", @"2×1", @"2×2", @"2×3", @"3×2", @"3×3"]) [self.layoutPicker addItemWithTitle:layout];
    [self.layoutPicker selectItemAtIndex:3];
    self.layoutPicker.target = self;
    self.layoutPicker.action = @selector(layoutChanged:);
    self.layoutPicker.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.layoutPicker];

    self.flipLayoutButton = [NSButton buttonWithTitle:@"⇄" target:self action:@selector(flipLayout:)];
    self.flipLayoutButton.frame = NSMakeRect(348, top, 30, 28);
    self.flipLayoutButton.toolTip = @"Поменять столбцы и строки";
    self.flipLayoutButton.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.flipLayoutButton];

    self.rotationPicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(384, top, 130, 28) pullsDown:NO];
    for (NSString *title in @[@"Поворот 0°", @"Поворот 90°", @"Поворот 180°", @"Поворот 270°"]) [self.rotationPicker addItemWithTitle:title];
    self.rotationPicker.target = self;
    self.rotationPicker.action = @selector(rotationChanged:);
    self.rotationPicker.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.rotationPicker];

    self.lutToggleButton = [NSButton buttonWithTitle:@"LUT выкл" target:self action:@selector(toggleLut:)];
    self.lutToggleButton.frame = NSMakeRect(520, top, 70, 28);
    self.lutToggleButton.enabled = NO;
    self.lutToggleButton.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.lutToggleButton];
    self.loadLutButton = [NSButton buttonWithTitle:@"Загрузить…" target:self action:@selector(loadLut:)];
    self.loadLutButton.frame = NSMakeRect(596, top, 82, 28);
    self.loadLutButton.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.loadLutButton];
    self.clearLutButton = [NSButton buttonWithTitle:@"×" target:self action:@selector(clearLut:)];
    self.clearLutButton.frame = NSMakeRect(682, top, 26, 28);
    self.clearLutButton.toolTip = @"Удалить загруженный 3D LUT";
    self.clearLutButton.enabled = NO;
    self.clearLutButton.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.clearLutButton];
    self.rangeModeButton = [NSButton buttonWithTitle:@"Полный" target:self action:@selector(toggleRangeMode:)];
    self.rangeModeButton.frame = NSMakeRect(714, top, 76, 28);
    self.rangeModeButton.toolTip = @"Интерпретация уровней входного RGB: полный или видео 16–235";
    self.rangeModeButton.autoresizingMask = NSViewMinYMargin;
    [content addSubview:self.rangeModeButton];

    self.statusLabel = [NSTextField labelWithString:@"Выберите устройство и начните preview."];
    self.statusLabel.frame = NSMakeRect(18, top - 30, content.bounds.size.width - 36, 20);
    self.statusLabel.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    // Keep status text available internally for diagnostics, but reserve no UI row.

    self.gridContainer = [[NSView alloc] initWithFrame:NSMakeRect(6, 6, content.bounds.size.width - 12, content.bounds.size.height - 56)];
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
    self.deviceRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:3.0 target:self selector:@selector(refreshDevices) userInfo:nil repeats:YES];
}

- (void)layoutChanged:(NSPopUpButton *)sender { (void)sender; [self buildGrid]; }

- (void)rotationChanged:(NSPopUpButton *)sender {
    self.rotationDegrees = (NSInteger)sender.indexOfSelectedItem * 90;
    [self layoutCells];
    for (NSUInteger i = 0; i < self.cellImageLayers.count; ++i) {
        [self layoutCellLabel:i];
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
    [self closeToolSettings];
    for (NSView *view in self.gridContainer.subviews) [view removeFromSuperview];
    [self.cells removeAllObjects];
    [self.clickSurfaces removeAllObjects];
    [self.cellImageLayers removeAllObjects];
    [self.cellLabels removeAllObjects];
    [self.cellSettingsButtons removeAllObjects];
    [self.cellReferenceButtons removeAllObjects];
    [self.cellReferenceHints removeAllObjects];
    switch (self.layoutPicker.indexOfSelectedItem) {
        case 1: self.layoutColumns = 1; self.layoutRows = 2; break;
        case 2: self.layoutColumns = 2; self.layoutRows = 1; break;
        case 3: self.layoutColumns = 2; self.layoutRows = 2; break;
        case 4: self.layoutColumns = 2; self.layoutRows = 3; break;
        case 5: self.layoutColumns = 3; self.layoutRows = 2; break;
        case 6: self.layoutColumns = 3; self.layoutRows = 3; break;
        default: self.layoutColumns = 1; self.layoutRows = 1; break;
    }
    self.flipLayoutButton.enabled = self.layoutColumns != self.layoutRows;
    for (NSInteger row = 0; row < self.layoutRows; ++row) {
        for (NSInteger column = 0; column < self.layoutColumns; ++column) {
            NSUInteger index = (NSUInteger)(row * self.layoutColumns + column);
            NSView *cell = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 220)];
            cell.wantsLayer = YES;
            cell.layer = [CALayer layer];
            cell.layer.backgroundColor = NSColor.blackColor.CGColor;
            cell.layer.borderColor = [NSColor colorWithWhite:0.35 alpha:1.0].CGColor;
            cell.layer.borderWidth = 1;
            cell.layer.masksToBounds = YES;

            CALayer *imageLayer = [CALayer layer];
            imageLayer.frame = cell.bounds;
            imageLayer.contentsGravity = kCAGravityResizeAspect;
            imageLayer.backgroundColor = NSColor.blackColor.CGColor;
            imageLayer.masksToBounds = YES;
            [cell.layer addSublayer:imageLayer];

            CATextLayer *label = [CATextLayer layer];
            label.alignmentMode = kCAAlignmentCenter;
            label.foregroundColor = NSColor.whiteColor.CGColor;
            label.backgroundColor = [NSColor colorWithWhite:0 alpha:0.68].CGColor;
            label.cornerRadius = 3;
            label.contentsScale = self.window.backingScaleFactor ?: 2.0;
            label.fontSize = 11;
            label.zPosition = 100;
            [cell.layer addSublayer:label];
            CATextLayer *zoomIcon = [CATextLayer layer];
            zoomIcon.string = @"⌕";
            zoomIcon.alignmentMode = kCAAlignmentCenter;
            zoomIcon.foregroundColor = NSColor.systemRedColor.CGColor;
            zoomIcon.backgroundColor = [NSColor colorWithWhite:0 alpha:0.65].CGColor;
            zoomIcon.cornerRadius = 4;
            zoomIcon.fontSize = 17;
            zoomIcon.contentsScale = self.window.backingScaleFactor ?: 2.0;
            zoomIcon.bounds = CGRectMake(0, 0, 28, 28);
            zoomIcon.position = CGPointMake(22, 22);
            zoomIcon.hidden = YES;
            zoomIcon.zPosition = 200;
            [cell.layer addSublayer:zoomIcon];

            DITCellView *clickSurface = [[DITCellView alloc] initWithFrame:cell.bounds];
            clickSurface.interactionDelegate = self;
            clickSurface.cellIndex = index;
            clickSurface.wantsLayer = YES;
            clickSurface.layer.backgroundColor = NSColor.clearColor.CGColor;
            clickSurface.layer.opaque = NO;
            [cell addSubview:clickSurface];

            NSButton *settingsButton = [NSButton buttonWithTitle:@"☰" target:self action:@selector(openCellToolSettings:)];
            settingsButton.bezelStyle = NSBezelStyleRounded;
            settingsButton.controlSize = NSControlSizeSmall;
            settingsButton.font = [NSFont systemFontOfSize:15.0];
            settingsButton.tag = (NSInteger)index;
            settingsButton.toolTip = @"Настройки инструмента этой ячейки";
            settingsButton.hidden = YES;
            [cell addSubview:settingsButton];

            NSButton *openReference = DITMakeReferenceButton(@"folder", @"…", @"Открыть референс… (или перетащите файл в ячейку)", self, @selector(openReferenceButton:), (NSInteger)index);
            NSButton *captureReference = DITMakeReferenceButton(@"camera", @"📷", @"Сохранить текущий кадр как референс", self, @selector(captureReferenceButton:), (NSInteger)index);
            NSButton *libraryReference = DITMakeReferenceButton(@"photo.on.rectangle", @"▦", @"Выбрать референс из библиотеки", self, @selector(showReferenceLibraryButton:), (NSInteger)index);
            NSButton *deleteReference = DITMakeReferenceButton(@"trash", @"🗑", @"Удалить текущий референс из библиотеки…", self, @selector(deleteCurrentReferenceButton:), (NSInteger)index);
            NSButton *clearReference = DITMakeReferenceButton(@"xmark", @"×", @"Закрыть референс", self, @selector(clearReferenceButton:), (NSInteger)index);
            [cell addSubview:openReference];
            [cell addSubview:captureReference];
            [cell addSubview:libraryReference];
            [cell addSubview:deleteReference];
            [cell addSubview:clearReference];
            [self.cellReferenceButtons addObject:@[openReference, captureReference, libraryReference, deleteReference, clearReference]];

            CATextLayer *referenceHint = [CATextLayer layer];
            referenceHint.string = @"Перетащите изображение или откройте файл";
            referenceHint.alignmentMode = kCAAlignmentCenter;
            referenceHint.wrapped = YES;
            referenceHint.foregroundColor = [NSColor colorWithWhite:0.72 alpha:1.0].CGColor;
            referenceHint.fontSize = 11;
            referenceHint.contentsScale = self.window.backingScaleFactor ?: 2.0;
            referenceHint.zPosition = 50;
            referenceHint.hidden = YES;
            [cell.layer addSublayer:referenceHint];
            [self.cellReferenceHints addObject:referenceHint];

            cell.autoresizingMask = NSViewNotSizable;
            [self.gridContainer addSubview:cell];
            [self.cells addObject:cell];
            [self.clickSurfaces addObject:clickSurface];
            [self.cellImageLayers addObject:imageLayer];
            [self.cellLabels addObject:label];
            [self.cellZoomIcons addObject:zoomIcon];
            [self.cellSettingsButtons addObject:settingsButton];
        }
    }
    [self layoutCells];
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
    [self refreshActiveToolMask];
}

- (void)flipLayout:(id)sender {
    (void)sender;
    if (self.layoutColumns == self.layoutRows) return;
    NSInteger oldColumns = self.layoutColumns;
    self.layoutColumns = self.layoutRows;
    self.layoutRows = oldColumns;
    NSInteger selected = 0;
    if (self.layoutColumns == 1 && self.layoutRows == 2) selected = 1;
    else if (self.layoutColumns == 2 && self.layoutRows == 1) selected = 2;
    else if (self.layoutColumns == 2 && self.layoutRows == 3) selected = 4;
    else if (self.layoutColumns == 3 && self.layoutRows == 2) selected = 5;
    [self.layoutPicker selectItemAtIndex:selected];
    [self buildGrid];
}

- (void)gridFrameChanged:(NSNotification *)notification { (void)notification; [self layoutCells]; }

- (BOOL)referenceAspectForCell:(NSUInteger)index width:(CGFloat *)outWidth height:(CGFloat *)outHeight {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count ||
        self.cellModes[index].integerValue != 6) return NO;
    id reference = self.cellReferenceImages[index];
    if (reference == NSNull.null) return NO;
    CGImageRef image = [(NSImage *)reference CGImageForProposedRect:NULL context:nil hints:nil];
    if (!image || CGImageGetWidth(image) == 0 || CGImageGetHeight(image) == 0) return NO;
    *outWidth = (CGFloat)CGImageGetWidth(image);
    *outHeight = (CGFloat)CGImageGetHeight(image);
    return YES;
}

- (void)layoutCells {
    NSInteger columns = MAX(1, self.layoutColumns), rows = MAX(1, self.layoutRows);
    const CGFloat gap = 6.0;
    CGFloat width = MAX(1.0, (NSWidth(self.gridContainer.bounds) - gap * (columns - 1)) / columns);
    CGFloat height = MAX(1.0, (NSHeight(self.gridContainer.bounds) - gap * (rows - 1)) / rows);
    for (NSUInteger index = 0; index < self.cells.count; ++index) {
        NSInteger row = (NSInteger)index / columns;
        NSInteger column = (NSInteger)index % columns;
        NSView *cell = self.cells[index];
        cell.frame = NSMakeRect(column * (width + gap), NSHeight(self.gridContainer.bounds) - (row + 1) * height - row * gap, width, height);
        CGFloat sourceWidth = self.lastFrameWidth ?: 16.0;
        CGFloat sourceHeight = self.lastFrameHeight ?: 9.0;
        if (![self referenceAspectForCell:index width:&sourceWidth height:&sourceHeight]) {
            if (self.rotationDegrees == 90 || self.rotationDegrees == 270) { CGFloat swap = sourceWidth; sourceWidth = sourceHeight; sourceHeight = swap; }
        }
        BOOL horizontalLabel = width / height < sourceWidth / sourceHeight;
        CALayer *imageLayer = self.cellImageLayers[index];
        imageLayer.transform = CATransform3DIdentity;
        imageLayer.frame = horizontalLabel
            ? NSMakeRect(0, 17.0, width, MAX(1.0, height - 17.0))
            : NSMakeRect(21.0, 0, MAX(1.0, width - 21.0), height);
        self.cellZoomBaseCenters[index] = [NSValue valueWithPoint:imageLayer.position];
        [self applyCellZoom:index];
        self.clickSurfaces[index].frame = cell.bounds;
        [self updateCellSettingsButton:index];
        [self layoutCellLabel:index];
    }
}

- (void)updateCellSettingsButton:(NSUInteger)index {
    if (index >= self.cellSettingsButtons.count || index >= self.cellModes.count) return;
    NSButton *button = self.cellSettingsButtons[index];
    NSInteger mode = self.cellModes[index].integerValue;
    BOOL showSettings = mode >= 1 && mode != 6;
    button.hidden = !showSettings;
    if (showSettings) {
        NSRect bounds = self.cells[index].bounds;
        const CGFloat width = 28.0;
        const CGFloat height = 22.0;
        button.frame = NSMakeRect(MAX(4.0, CGRectGetWidth(bounds) - width - 6.0),
            MAX(6.0, CGRectGetHeight(bounds) - height - 6.0), width, height);
    }
    [self updateCellReferenceControls:index];
}

- (void)updateCellReferenceControls:(NSUInteger)index {
    if (index >= self.cellReferenceButtons.count || index >= self.cellReferenceHints.count ||
        index >= self.cellReferenceImages.count || index >= self.cellModes.count) return;
    NSArray<NSButton *> *buttons = self.cellReferenceButtons[index];
    BOOL isReference = self.cellModes[index].integerValue == 6;
    id reference = self.cellReferenceImages[index];
    BOOL hasImage = reference != NSNull.null;
    for (NSButton *button in buttons) button.hidden = !isReference;
    CATextLayer *hint = self.cellReferenceHints[index];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    hint.hidden = !(isReference && !hasImage);
    if (isReference) {
        NSRect bounds = self.cells[index].bounds;
        const CGFloat buttonWidth = 26.0, buttonHeight = 22.0, gap = 4.0;
        const CGFloat totalWidth = buttonWidth * (CGFloat)buttons.count + gap * (CGFloat)(buttons.count - 1);
        const CGFloat x = MAX(4.0, CGRectGetWidth(bounds) - totalWidth - 6.0);
        const CGFloat y = MAX(6.0, CGRectGetHeight(bounds) - buttonHeight - 6.0);
        for (NSUInteger i = 0; i < buttons.count; ++i)
            buttons[i].frame = NSMakeRect(x + i * (buttonWidth + gap), y, buttonWidth, buttonHeight);
        if (buttons.count >= 2) {
            buttons[buttons.count - 2].enabled = hasImage;
            buttons[buttons.count - 2].alphaValue = hasImage ? 1.0 : 0.45;
        }
        if (buttons.count) {
            buttons.lastObject.enabled = hasImage;
            buttons.lastObject.alphaValue = hasImage ? 1.0 : 0.45;
        }
        const CGFloat hintWidth = MAX(80.0, CGRectGetWidth(bounds) - 32.0);
        hint.bounds = CGRectMake(0, 0, hintWidth, 32.0);
        hint.position = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    }
    [CATransaction commit];
}

- (void)layoutCellLabel:(NSUInteger)index {
    if (index >= self.cellLabels.count) return;
    CATextLayer *label = self.cellLabels[index];
    NSInteger currentMode = self.cellModes[index].integerValue;
    NSString *title = DITToolTitles()[currentMode];
    if (currentMode == 4 && [self.cellToolSettings[index][@"scopeZoom"] doubleValue] >= 1.5)
        title = [title stringByAppendingString:@" · 2×"];
    if (self.cellZoomEnabled[index].boolValue) {
        NSString *indicator = [NSString stringWithFormat:@"  ⌕ %.1f×", [self.cellZoomScales[index] doubleValue]];
        NSString *full = [title stringByAppendingString:indicator];
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:full];
        [text addAttribute:NSForegroundColorAttributeName value:NSColor.whiteColor range:NSMakeRange(0, full.length)];
        [text addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:10.0] range:NSMakeRange(0, full.length)];
        label.string = text;
    } else label.string = title;
    const CGFloat width = CGRectGetWidth(self.cells[index].bounds);
    const CGFloat height = CGRectGetHeight(self.cells[index].bounds);
    CGFloat sourceWidth = self.lastFrameWidth ?: 16.0;
    CGFloat sourceHeight = self.lastFrameHeight ?: 9.0;
    if (![self referenceAspectForCell:index width:&sourceWidth height:&sourceHeight]) {
        if (self.rotationDegrees == 90 || self.rotationDegrees == 270) { CGFloat swap = sourceWidth; sourceWidth = sourceHeight; sourceHeight = swap; }
    }
    BOOL horizontal = width / height < sourceWidth / sourceHeight;
    label.wrapped = NO;
    label.truncationMode = kCATruncationEnd;
    label.fontSize = 10.0;
    label.backgroundColor = [NSColor colorWithWhite:0 alpha:0.68].CGColor;
    if (horizontal) {
        label.bounds = CGRectMake(0, 0, MAX(1.0, width - 4.0), 16.0);
        label.position = CGPointMake(width * 0.5, 7.7);
        label.transform = CATransform3DIdentity;
    } else {
        label.bounds = CGRectMake(0, 0, MAX(1.0, height - 4.0), 16.0);
        label.position = CGPointMake(9.7, height * 0.5);
        label.transform = CATransform3DMakeRotation(-static_cast<CGFloat>(M_PI_2), 0, 0, 1);
    }
}

- (NSMenu *)cell:(NSUInteger)index toolMenuForEvent:(NSEvent *)event {
    (void)event;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Инструмент ячейки"];
    for (NSUInteger mode = 0; mode < DITToolTitles().count; ++mode) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:DITToolTitles()[mode] action:@selector(cellToolMenuSelected:) keyEquivalent:@""];
        item.target = self;
        item.tag = (NSInteger)mode;
        item.representedObject = @(index);
        item.state = self.cellModes[index].integerValue == (NSInteger)mode ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    NSInteger currentMode = self.cellModes[index].integerValue;
    if (currentMode >= 1 && currentMode != 6) {
        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:@"Настроить…" action:@selector(showToolSettings:) keyEquivalent:@""];
        settings.target = self;
        settings.representedObject = @(index);
        [menu addItem:settings];
    } else if (currentMode == 6) {
        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *open = [[NSMenuItem alloc] initWithTitle:@"Открыть референс…" action:@selector(openReferenceMenu:) keyEquivalent:@""];
        open.target = self; open.representedObject = @(index); [menu addItem:open];
        NSMenuItem *capture = [[NSMenuItem alloc] initWithTitle:@"Сохранить текущий кадр как референс" action:@selector(captureReferenceMenu:) keyEquivalent:@""];
        capture.target = self; capture.representedObject = @(index); [menu addItem:capture];
        BOOL hasReference = index < self.cellReferenceImages.count && self.cellReferenceImages[index] != NSNull.null;
        NSMenuItem *remove = [[NSMenuItem alloc] initWithTitle:@"Удалить текущий референс…" action:@selector(deleteCurrentReferenceMenu:) keyEquivalent:@""];
        remove.target = self; remove.representedObject = @(index); remove.enabled = hasReference; [menu addItem:remove];
        NSMenuItem *clear = [[NSMenuItem alloc] initWithTitle:@"Закрыть референс" action:@selector(clearReferenceMenu:) keyEquivalent:@""];
        clear.target = self; clear.representedObject = @(index); clear.enabled = hasReference; [menu addItem:clear];
    }
    return menu;
}

- (void)cell:(NSUInteger)sourceIndex draggedTo:(NSUInteger)destinationIndex {
    if (sourceIndex >= self.cellModes.count || destinationIndex >= self.cellModes.count || sourceIndex == destinationIndex) return;
    [self closeToolSettings];
    @synchronized(self) {
        [self.pendingReferenceCaptures removeObject:@(sourceIndex)];
        [self.pendingReferenceCaptures removeObject:@(destinationIndex)];
    }
    [self.cellModes exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.cellToolSettings exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    if (sourceIndex < self.cellReferenceImages.count && destinationIndex < self.cellReferenceImages.count)
        [self.cellReferenceImages exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    if (sourceIndex < self.cellReferenceKeys.count && destinationIndex < self.cellReferenceKeys.count)
        [self.cellReferenceKeys exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.latestCellParades exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.latestCellVectorscopes exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.latestCellFalseColors exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.latestCellSkinTones exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.latestCellSaturations exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.cellZoomEnabled exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.cellZoomScales exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.cellZoomOffsets exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self.cellZoomBaseCenters exchangeObjectAtIndex:sourceIndex withObjectAtIndex:destinationIndex];
    [self updateCell:sourceIndex];
    [self updateCell:destinationIndex];
    [self refreshActiveToolMask];
}

- (void)cellToolMenuSelected:(NSMenuItem *)sender {
    NSUInteger index = [sender.representedObject unsignedIntegerValue];
    if (index >= self.cellModes.count) return;
    [self closeToolSettings];
    @synchronized(self) { [self.pendingReferenceCaptures removeObject:@(index)]; }
    self.cellModes[index] = @(sender.tag);
    if (sender.tag == 4 || sender.tag == 5) self.cellZoomEnabled[index] = @NO;
    [self updateCell:index];
    [self applyCellZoom:index];
    [self updateCellSettingsButton:index];
    [self layoutCellLabel:index];
    [self refreshActiveToolMask];
}

- (void)closeToolSettings {
    [self.toolSettingsWindow close];
    self.toolSettingsWindow = nil;
}

- (void)showToolSettings:(NSMenuItem *)sender {
    NSUInteger index = [sender.representedObject unsignedIntegerValue];
    if (index >= self.cellModes.count) return;
    [self openToolSettingsForCell:index];
}

- (void)openCellToolSettings:(NSButton *)sender {
    NSUInteger index = (NSUInteger)MAX(0, sender.tag);
    if (index >= self.cellModes.count) return;
    [self openToolSettingsForCell:index];
}

- (NSArray<NSDictionary *> *)settingsRowsForMode:(NSInteger)mode {
    if (mode == 1) return @[];
    if (mode == 2) return @[
        @{@"key":@"skinHue", @"title":@"Центр тона кожи, °", @"min":@0, @"max":@60, @"step":@0.5},
        @{@"key":@"skinMagenta", @"title":@"Ширина magenta, °", @"min":@1, @"max":@90, @"step":@0.5},
        @{@"key":@"skinGreen", @"title":@"Ширина green, °", @"min":@1, @"max":@90, @"step":@0.5},
        @{@"key":@"skinTolerance", @"title":@"Допуск «хорошо», °", @"min":@0, @"max":@45, @"step":@0.5},
        @{@"key":@"skinSatMin", @"title":@"Минимальная насыщенность", @"min":@0, @"max":@1, @"step":@0.01},
        @{@"key":@"lumaLow", @"title":@"Нижняя граница luma", @"min":@0, @"max":@1, @"step":@0.01},
        @{@"key":@"lumaHigh", @"title":@"Верхняя граница luma", @"min":@0, @"max":@1, @"step":@0.01}];
    if (mode == 3) return @[
        @{@"key":@"greenPosition", @"title":@"Положение зелёного", @"min":@0.05, @"max":@0.95, @"step":@0.01},
        @{@"key":@"rangeLow", @"title":@"Насыщенность от", @"min":@0, @"max":@1, @"step":@0.01},
        @{@"key":@"rangeHigh", @"title":@"Насыщенность до", @"min":@0, @"max":@1, @"step":@0.01},
        @{@"key":@"gamma", @"title":@"Гамма", @"min":@0.1, @"max":@4, @"step":@0.05},
        @{@"key":@"lumaLow", @"title":@"Нижняя граница luma", @"min":@0, @"max":@1, @"step":@0.01},
        @{@"key":@"lumaHigh", @"title":@"Верхняя граница luma", @"min":@0, @"max":@1, @"step":@0.01}];
    if (mode == 4) return @[
        @{@"key":@"scopeGridBrightness", @"title":@"Яркость сетки и overlays", @"min":@0, @"max":@2, @"step":@0.01},
        @{@"key":@"scopeDataBrightness", @"title":@"Яркость данных", @"min":@0, @"max":@6, @"step":@0.05},
        @{@"key":@"skinHue", @"title":@"Линия кожи, °", @"min":@0, @"max":@60, @"step":@0.5},
        @{@"key":@"scopeZoom", @"title":@"Масштаб (1× / 2×)", @"min":@1, @"max":@2, @"step":@1}];
    if (mode == 5) return @[
        @{@"key":@"paradeGridBrightness", @"title":@"Яркость сетки", @"min":@0, @"max":@2, @"step":@0.01},
        @{@"key":@"paradeDataBrightness", @"title":@"Яркость данных", @"min":@0, @"max":@6, @"step":@0.05},
        @{@"key":@"paradeGamma", @"title":@"Гамма parade", @"min":@0.5, @"max":@6, @"step":@0.05}];
    return @[];
}

- (void)openToolSettingsForCell:(NSUInteger)index {
    if (index >= self.cellModes.count) return;
    NSInteger mode = self.cellModes[index].integerValue;
    if (mode < 1 || mode >= (NSInteger)DITToolTitles().count || mode == 6) return;
    [self closeToolSettings];
    NSArray<NSDictionary *> *rows = [self settingsRowsForMode:mode];
    const CGFloat width = 440.0, rowHeight = 42.0;
    const CGFloat height = 54.0 + rowHeight * MAX(1.0, (CGFloat)rows.count);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable) backing:NSBackingStoreBuffered defer:NO];
    panel.title = [NSString stringWithFormat:@"%@ · ячейка %lu", DITToolTitles()[mode], (unsigned long)index + 1];
    NSView *content = panel.contentView;
    if (rows.count == 0) {
        NSTextField *note = [NSTextField labelWithString:@"Фиксированные параметры; смешивание с оригиналом — 100%."];
        note.frame = NSMakeRect(16, 26, width - 32, 20);
        note.font = [NSFont systemFontOfSize:11];
        [content addSubview:note];
    }
    for (NSUInteger row = 0; row < rows.count; ++row) {
        NSDictionary *descriptor = rows[row]; NSString *key = descriptor[@"key"];
        CGFloat y = height - 40.0 - rowHeight * (row + 1);
        NSTextField *label = [NSTextField labelWithString:descriptor[@"title"]];
        label.frame = NSMakeRect(16, y + 11, 185, 18); label.font = [NSFont systemFontOfSize:11]; [content addSubview:label];
        NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(205, y + 7, 175, 24)];
        slider.minValue = [descriptor[@"min"] doubleValue]; slider.maxValue = [descriptor[@"max"] doubleValue];
        slider.doubleValue = [self.cellToolSettings[index][key] doubleValue];
        if ([descriptor[@"step"] doubleValue] >= 1.0) { slider.numberOfTickMarks = 2; slider.allowsTickMarkValuesOnly = YES; }
        slider.continuous = YES; slider.identifier = key; slider.target = self;
        slider.action = @selector(toolSettingChanged:); [content addSubview:slider];
        NSTextField *value = [NSTextField labelWithString:[NSString stringWithFormat:@"%.2g", slider.doubleValue]];
        value.frame = NSMakeRect(384, y + 11, 46, 18); value.identifier = [@"value." stringByAppendingString:key];
        [content addSubview:value];
    }
    self.toolSettingsCellIndex = index;
    self.toolSettingsMode = mode;
    self.toolSettingsWindow = panel;
    [panel center]; [panel makeKeyAndOrderFront:nil];
}

- (void)updateToolSettingValue:(NSString *)key value:(double)value {
    for (NSView *view in self.toolSettingsWindow.contentView.subviews) {
        if ([view isKindOfClass:NSTextField.class] && [view.identifier isEqualToString:[@"value." stringByAppendingString:key]])
            ((NSTextField *)view).stringValue = [NSString stringWithFormat:@"%.2g", value];
    }
}

- (void)toolSettingChanged:(NSSlider *)sender {
    NSUInteger index = self.toolSettingsCellIndex;
    if (index >= self.cellToolSettings.count || index >= self.cellModes.count ||
        self.cellModes[index].integerValue != self.toolSettingsMode) return;
    NSString *key = sender.identifier;
    @synchronized(self) { self.cellToolSettings[index][key] = @(sender.doubleValue); }
    [self updateToolSettingValue:key value:sender.doubleValue];
    [self layoutCellLabel:index];
    [self refreshActiveToolMask];
}

- (void)refreshActiveToolMask {
    uint8_t mask = 0;
    for (NSUInteger index = 0; index < self.cells.count; ++index) {
        switch (self.cellModes[index].integerValue) {
            case 1: mask |= 1; break;
            case 2: mask |= 2; break;
            case 3: mask |= 8; break;
            case 4: mask |= 16; break;
            case 5: mask |= 32; break;
            default: break;
        }
    }
    self.activeToolMask = mask;
    [self syncCaptureCellState];
}

- (void)syncCaptureCellState {
    self.captureCellModes = [self.cellModes copy];
    NSMutableArray *settings = [NSMutableArray arrayWithCapacity:self.cellToolSettings.count];
    for (NSDictionary *item in self.cellToolSettings) [settings addObject:[item copy]];
    self.captureCellSettings = [settings copy];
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

- (void)loadLut:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    UTType *cubeType = [UTType typeWithFilenameExtension:@"cube"];
    if (cubeType) panel.allowedContentTypes = @[cubeType];
    panel.title = @"Загрузить 3D LUT (.cube)";
    if ([panel runModal] != NSModalResponseOK || !panel.URL) return;
    NSData *fileData = [NSData dataWithContentsOfURL:panel.URL];
    if (!fileData || fileData.length > 64 * 1024 * 1024) {
        self.statusLabel.stringValue = @"Не удалось прочитать LUT или файл слишком велик (лимит 64 МБ).";
        return;
    }
    NSString *text = [[NSString alloc] initWithData:fileData encoding:NSUTF8StringEncoding];
    if (!text) {
        self.statusLabel.stringValue = @"LUT должен быть текстовым UTF-8 файлом .cube.";
        return;
    }
    dit::LutParseResult result = dit::parse_cube_lut(text.UTF8String);
    if (!result.lut) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"LUT не загружен: %@.",
            [NSString stringWithUTF8String:result.error.c_str()]];
        return;
    }
    NSData *cubeData = [NSData dataWithBytes:result.lut->rgba.data()
        length:result.lut->rgba.size() * sizeof(float)];
    CIFilter *cubeFilter = [CIFilter filterWithName:@"CIColorCube"];
    [cubeFilter setValue:@(result.lut->dimension) forKey:@"inputCubeDimension"];
    [cubeFilter setValue:cubeData forKey:@"inputCubeData"];
    [cubeFilter setValue:[CIImage imageWithColor:CIColor.blackColor] forKey:kCIInputImageKey];
    if (!cubeFilter || !cubeFilter.outputImage || !self.lutDomainKernel) {
        self.statusLabel.stringValue = @"Core Image не смог подготовить этот 3D LUT.";
        return;
    }
    CIVector *domainMin = [CIVector vectorWithX:result.lut->domain_min[0]
        Y:result.lut->domain_min[1] Z:result.lut->domain_min[2]];
    CIVector *domainMax = [CIVector vectorWithX:result.lut->domain_max[0]
        Y:result.lut->domain_max[1] Z:result.lut->domain_max[2]];
    CIImage *probeInput = [[CIImage imageWithColor:CIColor.blackColor]
        imageByCroppingToRect:CGRectMake(0, 0, 1, 1)];
    CIImage *probeNormalized = [self.lutDomainKernel applyWithExtent:probeInput.extent
        arguments:@[probeInput, domainMin, domainMax]];
    CIImage *probeCube = [probeNormalized imageByApplyingFilter:@"CIColorCube" withInputParameters:@{
        @"inputCubeDimension": @(result.lut->dimension), @"inputCubeData": cubeData
    }];
    CGImageRef probe = probeCube ? [self.ciContext createCGImage:probeCube fromRect:CGRectMake(0, 0, 1, 1)] : nullptr;
    if (!probe) {
        self.statusLabel.stringValue = @"Core Image не может применить этот 3D LUT; активный LUT не изменён.";
        return;
    }
    CGImageRelease(probe);
    @synchronized(self) {
        self.lutData = cubeData;
        self.lutDimension = result.lut->dimension;
        self.lutDomainMin = domainMin;
        self.lutDomainMax = domainMax;
        self.lutEnabled = YES;
        ++self.lutGeneration;
    }
    self.latestLutPreview = nil;
    self.lutToggleButton.title = @"LUT вкл";
    self.lutToggleButton.enabled = YES;
    self.clearLutButton.enabled = YES;
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Загружен 3D LUT: %@ · %u³", panel.URL.lastPathComponent,
        result.lut->dimension];
}

- (void)toggleLut:(id)sender {
    (void)sender;
    @synchronized(self) {
        if (!self.lutData) return;
        self.lutEnabled = !self.lutEnabled;
        ++self.lutGeneration;
    }
    self.lutToggleButton.title = self.lutEnabled ? @"LUT вкл" : @"LUT выкл";
    [self resetLatestCellImages];
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
    self.statusLabel.stringValue = self.lutEnabled ? @"3D LUT включён для preview и инструментов." : @"3D LUT отключён; исходный сигнал восстановлен.";
}

- (void)toggleRangeMode:(id)sender {
    (void)sender;
    @synchronized(self) {
        self.videoRangeEnabled = !self.videoRangeEnabled;
        ++self.lutGeneration;
    }
    self.rangeModeButton.title = self.videoRangeEnabled ? @"Видео" : @"Полный";
    [self resetLatestCellImages];
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
}

- (void)clearLut:(id)sender {
    (void)sender;
    @synchronized(self) {
        self.lutData = nil;
        self.lutDimension = 0;
        self.lutDomainMin = nil;
        self.lutDomainMax = nil;
        self.lutEnabled = NO;
        ++self.lutGeneration;
    }
    self.lutToggleButton.title = @"LUT выкл";
    self.lutToggleButton.enabled = NO;
    self.clearLutButton.enabled = NO;
    [self resetLatestCellImages];
    for (NSUInteger index = 0; index < self.cells.count; ++index) [self updateCell:index];
    self.statusLabel.stringValue = @"3D LUT отключён.";
}

- (void)openReferenceButton:(NSButton *)sender { [self openReferenceForCell:(NSUInteger)MAX(0, sender.tag)]; }
- (void)captureReferenceButton:(NSButton *)sender { [self captureReferenceForCell:(NSUInteger)MAX(0, sender.tag)]; }
- (void)clearReferenceButton:(NSButton *)sender { [self clearReferenceForCell:(NSUInteger)MAX(0, sender.tag)]; }
- (void)openReferenceMenu:(NSMenuItem *)sender { [self openReferenceForCell:[sender.representedObject unsignedIntegerValue]]; }
- (void)captureReferenceMenu:(NSMenuItem *)sender { [self captureReferenceForCell:[sender.representedObject unsignedIntegerValue]]; }
- (void)clearReferenceMenu:(NSMenuItem *)sender { [self clearReferenceForCell:[sender.representedObject unsignedIntegerValue]]; }

- (void)showReferenceError:(NSString *)message {
    self.statusLabel.stringValue = message;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Референс не изменён";
    alert.informativeText = message;
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)addReferenceToLibrary:(NSImage *)image name:(NSString *)name key:(NSString *)key {
    if (!image || !key) return;
    NSString *displayName = name.length ? name : @"Референс";
    NSImage *thumbnail = DITReferenceThumbnail(image, NSMakeSize(72.0, 54.0));
    NSDictionary *entry = @{@"key": key, @"name": displayName, @"image": image,
        @"thumbnail": thumbnail ?: NSNull.null};
    for (NSUInteger i = 0; i < self.referenceLibrary.count; ++i) {
        if ([self.referenceLibrary[i][@"key"] isEqualToString:key]) {
            self.referenceLibrary[i] = entry;
            return;
        }
    }
    [self.referenceLibrary addObject:entry];
}

- (void)showReferenceLibraryForCell:(NSUInteger)index relativeToRect:(NSRect)rect
    ofView:(NSView *)view preferredEdge:(NSRectEdge)edge {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count || !view) return;
    if (self.referenceLibraryPopover) { [self.referenceLibraryPopover close]; self.referenceLibraryPopover = nil; }
    self.referenceLibraryCellIndex = index;
    const CGFloat width = 360.0, rowHeight = 66.0;
    const NSUInteger count = self.referenceLibrary.count;
    const CGFloat visibleRows = MIN((CGFloat)MAX(1, (NSInteger)count), 6.0);
    const CGFloat height = count ? visibleRows * rowHeight + 8.0 : 56.0;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    if (count == 0) {
        NSTextField *empty = [NSTextField labelWithString:@"Пока пусто — загрузите или перетащите изображение"];
        empty.frame = NSMakeRect(12, 17, width - 24, 20);
        empty.font = [NSFont systemFontOfSize:12.0];
        empty.textColor = NSColor.secondaryLabelColor;
        [content addSubview:empty];
    } else {
        const CGFloat documentHeight = count * rowHeight + 8.0;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:content.bounds];
        scroll.drawsBackground = NO;
        scroll.hasVerticalScroller = YES;
        scroll.autohidesScrollers = YES;
        scroll.borderType = NSNoBorder;
        DITFlippedView *document = [[DITFlippedView alloc] initWithFrame:NSMakeRect(0, 0, width, documentHeight)];
        for (NSUInteger i = 0; i < count; ++i) {
            NSDictionary *entry = self.referenceLibrary[i];
            DITReferenceRowButton *row = [[DITReferenceRowButton alloc] initWithFrame:NSMakeRect(8, 4 + i * rowHeight, width - 16, rowHeight - 6)];
            row.bordered = NO;
            row.title = @"";
            row.tag = (NSInteger)i;
            row.target = self;
            row.action = @selector(selectReferenceFromLibraryButton:);
            row.wantsLayer = YES;
            row.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.08].CGColor;
            row.layer.cornerRadius = 7.0;
            row.layer.borderWidth = 0.5;
            row.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.16].CGColor;
            NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 3, 72, 54)];
            imageView.imageFrameStyle = NSImageFrameNone;
            imageView.imageAlignment = NSImageAlignCenter;
            imageView.imageScaling = NSImageScaleProportionallyDown;
            id thumbnail = entry[@"thumbnail"];
            if ([thumbnail isKindOfClass:NSImage.class]) imageView.image = thumbnail;
            [row addSubview:imageView];
            NSTextField *label = [NSTextField labelWithString:entry[@"name"] ?: @"Референс"];
            label.frame = NSMakeRect(92, 19, CGRectGetWidth(row.bounds) - 102, 22);
            label.font = [NSFont systemFontOfSize:13.0];
            label.textColor = NSColor.labelColor;
            label.lineBreakMode = NSLineBreakByTruncatingMiddle;
            [row addSubview:label];
            [document addSubview:row];
        }
        scroll.documentView = document;
        [content addSubview:scroll];
    }
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = content;
    NSPopover *popover = [[NSPopover alloc] init];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    popover.animates = YES;
    self.referenceLibraryPopover = popover;
    [popover showRelativeToRect:rect ofView:view preferredEdge:edge];
}

- (void)showReferenceLibraryButton:(NSButton *)sender {
    NSUInteger index = (NSUInteger)MAX(0, sender.tag);
    [self showReferenceLibraryForCell:index relativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMinY];
}

- (void)selectReferenceFromLibraryButton:(NSButton *)sender {
    NSInteger libraryIndex = sender.tag;
    NSUInteger cellIndex = self.referenceLibraryCellIndex;
    [self.referenceLibraryPopover close];
    self.referenceLibraryPopover = nil;
    if (libraryIndex < 0 || libraryIndex >= (NSInteger)self.referenceLibrary.count) return;
    [self applyReferenceLibraryEntry:self.referenceLibrary[(NSUInteger)libraryIndex] toCell:cellIndex];
}

- (void)applyReferenceLibraryEntry:(NSDictionary *)entry toCell:(NSUInteger)index {
    if (!entry || index >= self.cellReferenceImages.count || index >= self.cellModes.count) return;
    NSImage *image = entry[@"image"];
    if (!image) return;
    [self closeToolSettings];
    @synchronized(self) { [self.pendingReferenceCaptures removeObject:@(index)]; }
    self.cellModes[index] = @6;
    self.cellReferenceImages[index] = image;
    if (index < self.cellReferenceKeys.count) self.cellReferenceKeys[index] = entry[@"key"] ?: NSNull.null;
    [self updateCell:index];
    [self applyCellZoom:index];
    [self refreshActiveToolMask];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Референс из библиотеки: %@", entry[@"name"]];
}

- (void)deleteCurrentReferenceButton:(NSButton *)sender { [self deleteCurrentReferenceForCell:(NSUInteger)MAX(0, sender.tag)]; }
- (void)deleteCurrentReferenceMenu:(NSMenuItem *)sender { [self deleteCurrentReferenceForCell:[sender.representedObject unsignedIntegerValue]]; }

- (void)deleteCurrentReferenceForCell:(NSUInteger)index {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count) return;
    id reference = self.cellReferenceImages[index];
    if (reference == NSNull.null) return;
    id storedKey = index < self.cellReferenceKeys.count ? self.cellReferenceKeys[index] : NSNull.null;
    NSString *key = [storedKey isKindOfClass:NSString.class] ? storedKey : nil;
    NSString *name = nil;
    NSInteger libraryIndex = -1;
    for (NSUInteger i = 0; i < self.referenceLibrary.count; ++i) {
        NSDictionary *entry = self.referenceLibrary[i];
        BOOL matches = key ? [entry[@"key"] isEqualToString:key] : (entry[@"image"] == reference);
        if (matches) { libraryIndex = (NSInteger)i; key = entry[@"key"]; name = entry[@"name"]; break; }
    }
    NSString *text = (name.length && libraryIndex >= 0)
        ? [NSString stringWithFormat:@"Удалить «%@» из библиотеки референсов? Референс в этой ячейке будет закрыт.", name]
        : @"Закрыть референс в этой ячейке?";
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Удалить референс?";
    alert.informativeText = text;
    [alert addButtonWithTitle:@"Удалить"];
    [alert addButtonWithTitle:@"Отмена"];
    alert.buttons[0].hasDestructiveAction = YES;
    __weak DeviceListDelegate *weakSelf = self;
    NSString *targetKey = key;
    NSInteger targetLibraryIndex = libraryIndex;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        DeviceListDelegate *strongSelf = weakSelf;
        if (strongSelf) [strongSelf finishDeleteCurrentReferenceForCell:index libraryIndex:targetLibraryIndex key:targetKey];
    }];
}

- (void)finishDeleteCurrentReferenceForCell:(NSUInteger)index libraryIndex:(NSInteger)libraryIndex key:(NSString *)key {
    NSString *removedName = nil;
    if (key) {
        for (NSUInteger i = 0; i < self.referenceLibrary.count; ++i) {
            if ([self.referenceLibrary[i][@"key"] isEqualToString:key]) {
                removedName = self.referenceLibrary[i][@"name"];
                [self.referenceLibrary removeObjectAtIndex:i];
                break;
            }
        }
    } else if (libraryIndex >= 0 && libraryIndex < (NSInteger)self.referenceLibrary.count) {
        removedName = self.referenceLibrary[(NSUInteger)libraryIndex][@"name"];
        [self.referenceLibrary removeObjectAtIndex:(NSUInteger)libraryIndex];
    }
    if (index < self.cellReferenceImages.count && index < self.cellModes.count) {
        BOOL hasStoredKey = index < self.cellReferenceKeys.count && [self.cellReferenceKeys[index] isKindOfClass:NSString.class];
        BOOL sameReference = key ? (hasStoredKey && [self.cellReferenceKeys[index] isEqualToString:key])
                                 : (self.cellReferenceImages[index] != NSNull.null);
        if (sameReference) {
            @synchronized(self) { [self.pendingReferenceCaptures removeObject:@(index)]; }
            self.cellReferenceImages[index] = NSNull.null;
            if (index < self.cellReferenceKeys.count) self.cellReferenceKeys[index] = NSNull.null;
            [self updateCell:index];
        }
    }
    if (removedName) self.statusLabel.stringValue = [NSString stringWithFormat:@"Удалён из библиотеки референсов: %@", removedName];
    else self.statusLabel.stringValue = @"Референс закрыт.";
}

- (void)openReferenceForCell:(NSUInteger)index {
    if (index >= self.cellModes.count) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.allowedContentTypes = @[UTTypeImage];
    panel.title = @"Открыть референсное изображение";
    if ([panel runModal] == NSModalResponseOK && panel.URL) [self loadReferenceURL:panel.URL forCell:index];
}

- (BOOL)loadReferenceURL:(NSURL *)url forCell:(NSUInteger)index {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count) return NO;
    NSNumber *fileSize = nil;
    [url getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil];
    if (fileSize && fileSize.unsignedLongLongValue > 100ULL * 1024ULL * 1024ULL) {
        [self showReferenceError:@"Файл больше 100 МБ."];
        return NO;
    }
    NSImage *image = [[NSImage alloc] initWithContentsOfURL:url];
    CGImageRef probe = image ? [image CGImageForProposedRect:NULL context:nil hints:nil] : nullptr;
    if (!image || !image.isValid || !probe || CGImageGetWidth(probe) == 0 || CGImageGetHeight(probe) == 0) {
        [self showReferenceError:@"Не удалось открыть изображение. Выберите PNG, JPEG или другой поддерживаемый формат."];
        return NO;
    }
    [self closeToolSettings];
    @synchronized(self) { [self.pendingReferenceCaptures removeObject:@(index)]; }
    self.cellModes[index] = @6;
    self.cellReferenceImages[index] = image;
    if (index < self.cellReferenceKeys.count) self.cellReferenceKeys[index] = url.path;
    [self addReferenceToLibrary:image name:url.lastPathComponent ?: url.path key:url.path];
    [self updateCell:index];
    [self applyCellZoom:index];
    [self refreshActiveToolMask];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Референс загружен: %@", url.lastPathComponent ?: url.path];
    return YES;
}

- (BOOL)cell:(NSUInteger)index dropReferenceURL:(NSURL *)url {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count) return NO;
    return [self loadReferenceURL:url forCell:index];
}

- (void)captureReferenceForCell:(NSUInteger)index {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count) return;
    if (!self.captureSession || !self.selectedDevice) {
        [self showReferenceError:@"Нет активного кадра: выберите камеру для сохранения референса."];
        return;
    }
    if (self.cellModes[index].integerValue != 6) {
        [self closeToolSettings];
        self.cellModes[index] = @6;
        [self updateCell:index];
        [self applyCellZoom:index];
        [self refreshActiveToolMask];
    }
    @synchronized(self) { [self.pendingReferenceCaptures addObject:@(index)]; }
    self.statusLabel.stringValue = @"Текущий кадр будет сохранён как референс.";
}

- (void)clearReferenceForCell:(NSUInteger)index {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count) return;
    @synchronized(self) { [self.pendingReferenceCaptures removeObject:@(index)]; }
    if (self.cellReferenceImages[index] == NSNull.null) return;
    self.cellReferenceImages[index] = NSNull.null;
    if (index < self.cellReferenceKeys.count) self.cellReferenceKeys[index] = NSNull.null;
    [self updateCell:index];
    self.statusLabel.stringValue = @"Референс закрыт.";
}

- (void)cell:(NSUInteger)index clickedAtPoint:(NSPoint)point { (void)index; (void)point; }

- (CIImage *)ciImageForReferenceImage:(NSImage *)image {
    if (!image) return nil;
    CGImageRef cgImage = [image CGImageForProposedRect:NULL context:nil hints:nil];
    return cgImage ? [CIImage imageWithCGImage:cgImage] : nil;
}

- (void)beginReferenceFeedForCell:(NSUInteger)index {
    if (index >= self.cellReferenceImages.count || index >= self.cellModes.count) return;
    if (self.cellModes[index].integerValue != 6) return;
    id reference = self.cellReferenceImages[index];
    if (reference == NSNull.null) return;
    NSImage *image = (NSImage *)reference;
    uint64_t generation = 0;
    @synchronized(self) {
        self.heldReferenceImage = image;
        ++self.feedGeneration;
        generation = self.feedGeneration;
    }
    __weak DeviceListDelegate *weakSelf = self;
    dispatch_async(self.renderQueue, ^{
        DeviceListDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSImage *active = nil;
        @synchronized(strongSelf) {
            if (strongSelf.feedGeneration == generation) active = strongSelf.heldReferenceImage;
        }
        if (!active) return;
        CIImage *ciImage = [strongSelf ciImageForReferenceImage:active];
        if (!ciImage) return;
        [strongSelf renderInputImage:ciImage applyRangeAndLut:NO allowCapture:NO forceScopes:YES];
    });
}

- (void)endReferenceFeed {
    BOOL hadReference = NO;
    @synchronized(self) {
        if (self.heldReferenceImage) {
            hadReference = YES;
            self.heldReferenceImage = nil;
            ++self.feedGeneration;
        }
    }
    if (!hadReference) return;
    [self resetLatestCellImages];
    for (NSUInteger i = 0; i < self.cells.count; ++i) [self updateCell:i];
}

- (void)cell:(NSUInteger)index pressBeganAtPoint:(NSPoint)point {
    (void)point;
    [self beginReferenceFeedForCell:index];
}

- (void)cellPressEnded:(NSUInteger)index {
    (void)index;
    [self endReferenceFeed];
}

- (void)cell:(NSUInteger)index doubleClickedAt:(NSPoint)point {
    if (index >= self.cells.count) return;
    NSInteger mode = self.cellModes[index].integerValue;
    if (mode == 4 || mode == 5) return;
    BOOL enable = !self.cellZoomEnabled[index].boolValue;
    self.cellZoomEnabled[index] = @(enable);
    if (enable && [self.cellZoomScales[index] doubleValue] < 2.0) self.cellZoomScales[index] = @2.0;
    CALayer *layer = self.cellImageLayers[index];
    NSPoint center = self.cellZoomBaseCenters[index].pointValue;
    NSPoint anchor = NSMakePoint(point.x - NSMinX(layer.frame), point.y - NSMinY(layer.frame));
    CGFloat scale = enable ? [self.cellZoomScales[index] doubleValue] : 1.0;
    NSPoint offset = enable ? NSMakePoint((center.x - anchor.x) * (scale - 1.0), (center.y - anchor.y) * (scale - 1.0)) : NSZeroPoint;
    self.cellZoomOffsets[index] = [NSValue valueWithPoint:offset];
    [self applyCellZoom:index];
    [self syncCaptureCellState];
}

- (void)cell:(NSUInteger)index zoomWheel:(CGFloat)delta at:(NSPoint)point {
    if (index >= self.cells.count || !self.cellZoomEnabled[index].boolValue ||
        self.cellModes[index].integerValue == 4 || self.cellModes[index].integerValue == 5) return;
    CALayer *layer = self.cellImageLayers[index];
    CGFloat oldScale = [self.cellZoomScales[index] doubleValue];
    CGFloat newScale = MAX(1.25, MIN(8.0, oldScale + (delta > 0 ? 0.15 : -0.15)));
    NSPoint center = self.cellZoomBaseCenters[index].pointValue;
    NSPoint oldOffset = self.cellZoomOffsets[index].pointValue;
    NSPoint cursor = NSMakePoint(NSMidX(layer.bounds) + (point.x - layer.position.x) / oldScale,
                                 NSMidY(layer.bounds) + (point.y - layer.position.y) / oldScale);
    NSPoint offset = NSMakePoint(cursor.x - center.x - (newScale / oldScale) * (cursor.x - center.x - oldOffset.x),
                                 cursor.y - center.y - (newScale / oldScale) * (cursor.y - center.y - oldOffset.y));
    self.cellZoomScales[index] = @(newScale);
    self.cellZoomOffsets[index] = [NSValue valueWithPoint:offset];
    [self applyCellZoom:index];
}

- (void)cell:(NSUInteger)index panBy:(NSPoint)delta {
    if (index >= self.cells.count || !self.cellZoomEnabled[index].boolValue) return;
    NSPoint offset = self.cellZoomOffsets[index].pointValue;
    self.cellZoomOffsets[index] = [NSValue valueWithPoint:NSMakePoint(offset.x + delta.x, offset.y + delta.y)];
    [self applyCellZoom:index];
}

- (void)applyCellZoom:(NSUInteger)index {
    BOOL enabled = self.cellZoomEnabled[index].boolValue;
    CGFloat scale = enabled ? [self.cellZoomScales[index] doubleValue] : 1.0;
    CALayer *layer = self.cellImageLayers[index];
    NSPoint offset = enabled ? self.cellZoomOffsets[index].pointValue : NSZeroPoint;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    NSPoint baseCenter = self.cellZoomBaseCenters[index].pointValue;
    layer.position = NSMakePoint(baseCenter.x + offset.x, baseCenter.y + offset.y);
    layer.transform = CATransform3DMakeScale(scale, scale, 1.0);
    [CATransaction commit];
    [self layoutCellLabel:index];
}

- (void)resetLatestCellImages {
    self.latestLutPreview = nil;
    self.latestVectorscope = nil;
    self.latestParade = nil;
    for (NSUInteger i = 0; i < self.latestCellParades.count; ++i) self.latestCellParades[i] = NSNull.null;
    for (NSUInteger i = 0; i < self.latestCellVectorscopes.count; ++i) self.latestCellVectorscopes[i] = NSNull.null;
    for (NSUInteger i = 0; i < self.latestCellFalseColors.count; ++i) self.latestCellFalseColors[i] = NSNull.null;
    for (NSUInteger i = 0; i < self.latestCellSkinTones.count; ++i) self.latestCellSkinTones[i] = NSNull.null;
    for (NSUInteger i = 0; i < self.latestCellSaturations.count; ++i) self.latestCellSaturations[i] = NSNull.null;
}

- (void)updateCell:(NSUInteger)index {
    if (index >= self.cells.count) return;
    CALayer *layer = self.cellImageLayers[index];
    NSInteger mode = self.cellModes[index].integerValue;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (mode == 0 && !(self.lutEnabled && self.lutData) && self.captureSession) {
        BOOL hasPreview = NO;
        layer.contents = self.latestLutPreview;
    } else {
        for (CALayer *child in [layer.sublayers copy])
            if ([child isKindOfClass:AVCaptureVideoPreviewLayer.class]) [child removeFromSuperlayer];
        id image = nil;
        switch (mode) {
            case 0: image = self.latestLutPreview; break;
            case 1: image = self.latestCellFalseColors[index] == NSNull.null ? nil : self.latestCellFalseColors[index]; break;
            case 2: image = self.latestCellSkinTones[index] == NSNull.null ? nil : self.latestCellSkinTones[index]; break;
            case 3: image = self.latestCellSaturations[index] == NSNull.null ? nil : self.latestCellSaturations[index]; break;
            case 4: { id cached = self.latestCellVectorscopes[index]; image = cached == NSNull.null ? self.latestVectorscope : cached; break; }
            case 5: { id cached = self.latestCellParades[index]; image = cached == NSNull.null ? self.latestParade : cached; break; }
            case 6: {
                id reference = index < self.cellReferenceImages.count ? self.cellReferenceImages[index] : NSNull.null;
                if (reference != NSNull.null) {
                    CGImageRef cgImage = [(NSImage *)reference CGImageForProposedRect:NULL context:nil hints:nil];
                    image = cgImage ? (__bridge id)cgImage : nil;
                }
                break;
            }
            default: image = nil; break;
        }
        layer.contents = image;
    }
    [CATransaction commit];
    [self updateCellSettingsButton:index];
    [self applyCellZoom:index];
    [self layoutCellLabel:index];
}

- (void)deviceSelectionChanged:(NSPopUpButton *)sender {
    NSString *deviceID = sender.selectedItem.representedObject;
    AVCaptureDevice *newDevice = nil;
    for (AVCaptureDevice *device in self.discovery.devices) {
        if ([device.uniqueID isEqualToString:deviceID]) { newDevice = device; break; }
    }
    if ([newDevice.uniqueID isEqualToString:self.selectedDevice.uniqueID] && newDevice) return;
    [self stopPreview];
    self.selectedDevice = newDevice;
    if (newDevice) [self startPreview];
    else self.statusLabel.stringValue = @"Выберите камеру из списка.";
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
    if (self.captureSession && !self.selectedDevice) [self stopPreview];
    if (!self.selectedDevice && !self.discovery.devices.count) self.statusLabel.stringValue = @"Камеры не найдены. Проверьте доступ macOS к камере.";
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
    if (![session canAddOutput:output]) { self.statusLabel.stringValue = @"Не удалось включить получение кадров."; return; }
    [session addOutput:output];
    [output setSampleBufferDelegate:self queue:self.renderQueue];
    self.captureSession = session;
    self.lastFrameTime = 0;
    self.captureStartedAt = CFAbsoluteTimeGetCurrent();
    self.lastScopeUpdate = 0;
    [self resetLatestCellImages];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Запуск %@…", device.localizedName];
    for (NSUInteger i = 0; i < self.cells.count; ++i) [self updateCell:i];
    self.signalTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(checkSignalFreshness:) userInfo:nil repeats:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [session startRunning];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.captureSession == session && !session.isRunning) {
                self.statusLabel.stringValue = @"AVFoundation не запустил видеопоток.";
            }
        });
    });
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection {
    (void)output; (void)connection;
    self.lastFrameTime = CFAbsoluteTimeGetCurrent();
    CMFormatDescriptionRef description = CMSampleBufferGetFormatDescription(sampleBuffer);
    CMVideoDimensions dimensions = description ? CMVideoFormatDescriptionGetDimensions(description) : (CMVideoDimensions){0, 0};
    BOOL frameSizeChanged = self.lastFrameWidth != dimensions.width || self.lastFrameHeight != dimensions.height;
    self.lastFrameWidth = dimensions.width;
    self.lastFrameHeight = dimensions.height;
    if (frameSizeChanged) dispatch_async(dispatch_get_main_queue(), ^{ [self layoutCells]; });

    NSImage *heldReference = nil;
    @synchronized(self) { heldReference = self.heldReferenceImage; }
    if (heldReference) {
        CIImage *referenceImage = [self ciImageForReferenceImage:heldReference];
        if (referenceImage) [self renderInputImage:referenceImage applyRangeAndLut:NO allowCapture:NO forceScopes:NO];
        return;
    }
    CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!pixelBuffer) return;
    CIImage *sourceImage = [CIImage imageWithCVPixelBuffer:pixelBuffer];
    [self renderInputImage:sourceImage applyRangeAndLut:YES allowCapture:YES forceScopes:NO];
}

- (void)renderInputImage:(CIImage *)sourceImage applyRangeAndLut:(BOOL)applyRangeAndLut allowCapture:(BOOL)allowCapture forceScopes:(BOOL)forceScopes {
    if (!sourceImage) return;
    BOOL isReferenceInput = !applyRangeAndLut;
    uint64_t activeFeedGeneration = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    NSMutableDictionary<NSNumber *, id> *falseColorImages = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, id> *skinToneImages = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, id> *saturationImages = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, id> *paradeImages = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, id> *vectorscopeImages = [NSMutableDictionary dictionary];
    id lutPreview = nil;
    NSData *activeLutData = nil;
    BOOL applyVideoRange = NO;
    CIVector *domainMin = nil;
    CIVector *domainMax = nil;
    uint32_t activeLutDimension = 0;
    uint64_t activeLutGeneration = 0;
    NSArray<NSDictionary<NSString *, NSNumber *> *> *settingsSnapshot = nil;
    NSArray<NSNumber *> *pendingCaptureCells = nil;
    @synchronized(self) {
        activeLutData = (applyRangeAndLut && self.lutEnabled) ? self.lutData : nil;
        applyVideoRange = applyRangeAndLut && self.videoRangeEnabled;
        domainMin = self.lutDomainMin;
        domainMax = self.lutDomainMax;
        activeLutDimension = self.lutDimension;
        activeLutGeneration = self.lutGeneration;
        settingsSnapshot = self.captureCellSettings;
        activeFeedGeneration = self.feedGeneration;
        pendingCaptureCells = allowCapture ? [self.pendingReferenceCaptures allObjects] : @[];
    }
    uint8_t activeMask = self.activeToolMask;
    NSArray<NSNumber *> *modes = self.captureCellModes;
    BOOL hasLivePreview = [modes containsObject:@0] || pendingCaptureCells.count > 0;
    BOOL hasScope = (activeMask & (16 | 32)) != 0;
    BOOL processScopes = hasScope && (forceScopes || now - self.lastScopeUpdate >= 0.1);
    if (processScopes) self.lastScopeUpdate = now;
    auto settingFloat = [](NSDictionary *settings, NSString *key, float fallback) {
        NSNumber *value = settings[key];
        return value ? value.floatValue : fallback;
    };
    BOOL processFrame = hasLivePreview || (activeMask & (1 | 2 | 8)) != 0 || processScopes;
    if (processFrame) {
        CIImage *inputImage = sourceImage;
        if (applyRangeAndLut) {
            if (applyVideoRange && self.videoRangeKernel) {
                CIImage *expanded = [self.videoRangeKernel applyWithExtent:sourceImage.extent arguments:@[sourceImage]];
                if (expanded) inputImage = expanded;
            }
            if (activeLutData && activeLutDimension >= 2 && domainMin && domainMax && self.lutDomainKernel) {
                CIImage *normalized = [self.lutDomainKernel applyWithExtent:inputImage.extent
                    arguments:@[inputImage, domainMin, domainMax]];
                CIImage *mapped = [normalized imageByApplyingFilter:@"CIColorCube" withInputParameters:@{
                    @"inputCubeDimension": @(activeLutDimension), @"inputCubeData": activeLutData
                }];
                if (mapped) inputImage = mapped;
            }
        }
        NSInteger rotation = self.rotationDegrees;
        if (rotation == 90) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationRight];
        else if (rotation == 180) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationDown];
        else if (rotation == 270) inputImage = [inputImage imageByApplyingOrientation:kCGImagePropertyOrientationLeft];
        CGRect extent = inputImage.extent;
        if (hasLivePreview) lutPreview = (__bridge_transfer id)[self.ciContext createCGImage:inputImage fromRect:extent];
        if ((activeMask & 1) && self.falseColorKernel) {
            CIImage *mapped = [self.falseColorKernel applyWithExtent:extent arguments:@[inputImage]];
            id image = mapped ? (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent] : nil;
            if (image) {
                for (NSUInteger i = 0; i < modes.count; ++i)
                    if (modes[i].integerValue == 1) falseColorImages[@(i)] = image;
            }
        }
        if ((activeMask & 2) && self.skinToneKernel) {
            NSMutableDictionary<NSString *, id> *cache = [NSMutableDictionary dictionary];
            for (NSUInteger i = 0; i < modes.count; ++i) {
                if (modes[i].integerValue != 2 || i >= settingsSnapshot.count) continue;
                NSDictionary *settings = settingsSnapshot[i];
                float hue = std::clamp(settingFloat(settings, @"skinHue", 19.0f), 0.0f, 60.0f);
                float magenta = std::clamp(settingFloat(settings, @"skinMagenta", 10.0f), 1.0f, 90.0f);
                float green = std::clamp(settingFloat(settings, @"skinGreen", 10.0f), 1.0f, 90.0f);
                float tolerance = std::clamp(settingFloat(settings, @"skinTolerance", 3.0f), 0.0f, 45.0f);
                float satMin = std::clamp(settingFloat(settings, @"skinSatMin", 0.08f), 0.0f, 1.0f);
                float lumaLow = std::clamp(settingFloat(settings, @"lumaLow", 0.10f), 0.0f, 1.0f);
                float lumaHigh = std::clamp(settingFloat(settings, @"lumaHigh", 0.80f), 0.0f, 1.0f);
                NSString *key = [NSString stringWithFormat:@"%.3f/%.3f/%.3f/%.3f/%.3f/%.3f/%.3f", hue, magenta, green, tolerance, satMin, lumaLow, lumaHigh];
                id cached = cache[key];
                if (!cached) {
                    CIImage *mapped = [self.skinToneKernel applyWithExtent:extent arguments:@[inputImage, @(hue), @(magenta), @(green), @(tolerance), @(satMin), @(lumaLow), @(lumaHigh)]];
                    id image = mapped ? (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent] : nil;
                    cached = image ?: NSNull.null;
                    cache[key] = cached;
                }
                if (cached != NSNull.null) skinToneImages[@(i)] = cached;
            }
        }
        if ((activeMask & 8) && self.saturationKernel) {
            NSMutableDictionary<NSString *, id> *cache = [NSMutableDictionary dictionary];
            for (NSUInteger i = 0; i < modes.count; ++i) {
                if (modes[i].integerValue != 3 || i >= settingsSnapshot.count) continue;
                NSDictionary *settings = settingsSnapshot[i];
                float greenStop = std::clamp(settingFloat(settings, @"greenPosition", 0.50f), 0.05f, 0.95f);
                float lumaLow = std::clamp(settingFloat(settings, @"lumaLow", 0.10f), 0.0f, 1.0f);
                float lumaHigh = std::clamp(settingFloat(settings, @"lumaHigh", 0.80f), 0.0f, 1.0f);
                float rangeLow = std::clamp(settingFloat(settings, @"rangeLow", 0.0f), 0.0f, 1.0f);
                float rangeHigh = std::clamp(settingFloat(settings, @"rangeHigh", 1.0f), 0.0f, 1.0f);
                float gamma = std::clamp(settingFloat(settings, @"gamma", 1.0f), 0.1f, 4.0f);
                NSString *key = [NSString stringWithFormat:@"%.3f/%.3f/%.3f/%.3f/%.3f/%.3f", greenStop, lumaLow, lumaHigh, rangeLow, rangeHigh, gamma];
                id cached = cache[key];
                if (!cached) {
                    CIImage *mapped = [self.saturationKernel applyWithExtent:extent arguments:@[inputImage, @(greenStop), @(lumaLow), @(lumaHigh), @(rangeLow), @(rangeHigh), @(gamma)]];
                    id image = mapped ? (__bridge_transfer id)[self.ciContext createCGImage:mapped fromRect:extent] : nil;
                    cached = image ?: NSNull.null;
                    cache[key] = cached;
                }
                if (cached != NSNull.null) saturationImages[@(i)] = cached;
            }
        }
        if (processScopes) {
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
                for (NSUInteger i = 0; i < modes.count; ++i) {
                    if (modes[i].integerValue != 4 || i >= settingsSnapshot.count) continue;
                    NSDictionary *settings = settingsSnapshot[i];
                    auto pixels = dit::build_vectorscope(scopeSource, scopeWidth, scopeHeight, rowBytes,
                        [settings[@"skinHue"] floatValue], [settings[@"scopeDataBrightness"] floatValue],
                        [settings[@"scopeGridBrightness"] floatValue], [settings[@"scopeZoom"] floatValue]);
                    id image = [self imageFromRGBABytes:pixels width:dit::vectorscope_size height:dit::vectorscope_size];
                    if (image) vectorscopeImages[@(i)] = image;
                }
            }
            if (activeMask & 32) {
                for (NSUInteger i = 0; i < modes.count; ++i) {
                    if (modes[i].integerValue != 5 || i >= settingsSnapshot.count) continue;
                    NSDictionary *settings = settingsSnapshot[i];
                    auto pixels = dit::build_rgb_parade(scopeSource, scopeWidth, scopeHeight, rowBytes,
                        [settings[@"paradeGamma"] floatValue], [settings[@"paradeDataBrightness"] floatValue],
                        [settings[@"paradeGridBrightness"] floatValue]);
                    id image = [self imageFromRGBABytes:pixels width:dit::parade_width height:dit::parade_height];
                    if (image) paradeImages[@(i)] = image;
                }
            }
        }
    }

    if (falseColorImages.count || skinToneImages.count || saturationImages.count || vectorscopeImages.count || paradeImages.count || lutPreview) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.captureSession && !isReferenceInput) return;
            @synchronized(self) {
                if (self.lutGeneration != activeLutGeneration || self.feedGeneration != activeFeedGeneration) return;
            }
            if (lutPreview) self.latestLutPreview = lutPreview;
            for (NSNumber *key in falseColorImages) {
                NSUInteger i = key.unsignedIntegerValue;
                if (i < self.latestCellFalseColors.count) self.latestCellFalseColors[i] = falseColorImages[key];
            }
            for (NSNumber *key in skinToneImages) {
                NSUInteger i = key.unsignedIntegerValue;
                if (i < self.latestCellSkinTones.count) self.latestCellSkinTones[i] = skinToneImages[key];
            }
            for (NSNumber *key in saturationImages) {
                NSUInteger i = key.unsignedIntegerValue;
                if (i < self.latestCellSaturations.count) self.latestCellSaturations[i] = saturationImages[key];
            }
            for (NSNumber *key in vectorscopeImages) {
                NSUInteger i = key.unsignedIntegerValue;
                if (i < self.latestCellVectorscopes.count) self.latestCellVectorscopes[i] = vectorscopeImages[key];
            }
            for (NSNumber *key in paradeImages) {
                NSUInteger i = key.unsignedIntegerValue;
                if (i < self.latestCellParades.count) self.latestCellParades[i] = paradeImages[key];
            }
            for (NSUInteger i = 0; i < self.cells.count; ++i) {
                NSInteger mode = self.cellModes[i].integerValue;
                if (mode == 0 && lutPreview) self.cellImageLayers[i].contents = lutPreview;
                else if (mode == 1 && falseColorImages[@(i)]) self.cellImageLayers[i].contents = falseColorImages[@(i)];
                else if (mode == 2 && skinToneImages[@(i)]) self.cellImageLayers[i].contents = skinToneImages[@(i)];
                else if (mode == 3 && saturationImages[@(i)]) self.cellImageLayers[i].contents = saturationImages[@(i)];
                else if (mode == 4 && vectorscopeImages[@(i)]) self.cellImageLayers[i].contents = vectorscopeImages[@(i)];
                else if (mode == 5 && paradeImages[@(i)]) self.cellImageLayers[i].contents = paradeImages[@(i)];
            }
            if (lutPreview && pendingCaptureCells.count) {
                CGImageRef snapshotImage = (__bridge CGImageRef)lutPreview;
                NSImage *snapshot = snapshotImage ? [[NSImage alloc] initWithCGImage:snapshotImage
                    size:NSMakeSize(CGImageGetWidth(snapshotImage), CGImageGetHeight(snapshotImage))] : nil;
                if (snapshot) {
                    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
                    formatter.dateFormat = @"HH:mm:ss";
                    NSString *captureName = [NSString stringWithFormat:@"Кадр %@", [formatter stringFromDate:[NSDate date]]];
                    NSString *captureKey = [NSString stringWithFormat:@"capture:%.6f", CFAbsoluteTimeGetCurrent()];
                    NSMutableArray<NSNumber *> *applied = [NSMutableArray array];
                    for (NSNumber *cellNumber in pendingCaptureCells) {
                        NSUInteger cellIndex = cellNumber.unsignedIntegerValue;
                        if (cellIndex >= self.cellReferenceImages.count || cellIndex >= self.cellModes.count) continue;
                        BOOL stillPending = NO;
                        @synchronized(self) { stillPending = [self.pendingReferenceCaptures containsObject:cellNumber]; }
                        if (!stillPending) continue;
                        self.cellReferenceImages[cellIndex] = snapshot;
                        if (cellIndex < self.cellReferenceKeys.count) self.cellReferenceKeys[cellIndex] = captureKey;
                        if (self.cellModes[cellIndex].integerValue == 6) [self updateCell:cellIndex];
                        [applied addObject:cellNumber];
                    }
                    @synchronized(self) { [self.pendingReferenceCaptures minusSet:[NSSet setWithArray:applied]]; }
                    if (applied.count) {
                        [self addReferenceToLibrary:snapshot name:captureName key:captureKey];
                        self.statusLabel.stringValue = @"Текущий кадр сохранён как референс.";
                    }
                }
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
    @synchronized(self) {
        [self.pendingReferenceCaptures removeAllObjects];
        if (self.heldReferenceImage) {
            self.heldReferenceImage = nil;
            ++self.feedGeneration;
        }
    }
    AVCaptureSession *session = self.captureSession;
    self.captureSession = nil;
    if (session) {
        for (AVCaptureOutput *output in session.outputs) if ([output isKindOfClass:AVCaptureVideoDataOutput.class]) [(AVCaptureVideoDataOutput *)output setSampleBufferDelegate:nil queue:NULL];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ if (session.isRunning) [session stopRunning]; });
    }
    for (NSUInteger i = 0; i < self.cellImageLayers.count; ++i) {
        CALayer *layer = self.cellImageLayers[i];
        CATextLayer *label = self.cellLabels[i];
        for (CALayer *child in [layer.sublayers copy]) if (child != label) [child removeFromSuperlayer];
        layer.contents = nil;
    }
    self.latestLutPreview = nil;
    if (self.selectedDevice) self.statusLabel.stringValue = [NSString stringWithFormat:@"Preview остановлен: %@", self.selectedDevice.localizedName];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.deviceRefreshTimer invalidate];
    self.deviceRefreshTimer = nil;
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
