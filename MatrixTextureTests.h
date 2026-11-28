//
//  MatrixTextureTests.h
//  RedPill Tests
//
//  Validates MatrixTexture behavior for the Metal migration.
//

#import <XCTest/XCTest.h>
#import "MatrixTexture.h"

@interface MatrixTextureTests : XCTestCase

- (MatrixTexture *)createTexture;
- (NSString *)glyphsPath;

@end
