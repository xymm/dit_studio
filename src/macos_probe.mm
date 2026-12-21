#import <AppKit/AppKit.h>

int main() {
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];
        [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"DIT Studio native toolchain probe";
        alert.informativeText = @"C++ and Objective-C++ are linked with AppKit. Camera capture and preview are not implemented yet.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    }
    return 0;
}
