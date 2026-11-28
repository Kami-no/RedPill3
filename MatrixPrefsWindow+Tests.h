//
//  MatrixPrefsWindow+Tests.h
//  Test-only category exposing private ivars for validation tests.
//

#import "MatrixPrefsWindow.h"

@interface MatrixPrefsWindow (Tests)

- (NSSlider *)testStripsOutlet;
- (NSButton *)testSpoonOutlet;
- (void)testResetWithStripsOutlet:(NSSlider *)stripsOutlet;

@end
