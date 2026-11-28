//
//  MatrixPrefsWindow+Tests.m
//  Test-only category implementing accessor methods for IBOutlet ivars.
//

#import "MatrixPrefsWindow+Tests.h"

@implementation MatrixPrefsWindow (Tests)

// Access the private IBOutlet ivars via pointer cast.
// The nib connects the outlets to the class's instance variables.
// From the same class's category, we can access them.

- (NSSlider *)testStripsOutlet {
    return self->strips;
}

- (NSButton *)testSpoonOutlet {
    return self->spoon;
}

- (void)testResetWithStripsOutlet:(NSSlider *)stripsOutlet {
    if (stripsOutlet) {
        [stripsOutlet setFloatValue:[STRIPS_DEFAULT floatValue]];
    }
    // Call the actual reset method with the real outlets
    [self reset:nil];
}

@end
