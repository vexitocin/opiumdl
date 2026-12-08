#import <Cocoa/Cocoa.h>
#import "OPAppDelegate.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        OPAppDelegate *delegate = [[OPAppDelegate alloc] init];
        [app setDelegate:delegate];
        [app run];
    }
    return 0;
}
