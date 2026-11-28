//
//  MatrixViewTests.h
//  RedPill Tests
//
//  Validates MatrixView lifecycle and parameter logic for the Metal migration.
//  Since MatrixView wraps ScreenSaverView (OS-level), these tests focus on
//  parameter handling, notification logic, and animation frame behavior.
//

#import <XCTest/XCTest.h>

@interface MatrixViewTests : XCTestCase

- (NSDictionary *)defaultParamsDictionary;

@end
