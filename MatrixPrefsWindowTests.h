//
//  MatrixPrefsWindowTests.h
//  RedPill Tests
//
//  Validates MatrixPrefsWindow behavior for the Metal migration.
//

#import <XCTest/XCTest.h>
#import "MatrixPrefsWindow.h"

@interface MatrixPrefsWindowTests : XCTestCase

- (MatrixPrefsWindow *)createPrefsWindow;
- (void)tearDown;

@end
