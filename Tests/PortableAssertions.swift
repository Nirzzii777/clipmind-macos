// Assertion adapter for Command Line Tools without XCTest.
// It runs the same test methods; CI with full Xcode uses XCTest.
import Foundation

enum PortableAssertions {
    static var failures = 0
    static func fail(_ message: String, file: StaticString, line: UInt) {
        failures += 1
        print("FAIL \(file):\(line) \(message)")
    }
}
class XCTestCase {}
func XCTFail(_ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    PortableAssertions.fail(message, file: file, line: line)
}
func XCTAssertTrue(_ value: @autoclosure () throws -> Bool, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) rethrows {
    if try !value() { PortableAssertions.fail("Expected true. " + message, file: file, line: line) }
}
func XCTAssertFalse(_ value: @autoclosure () throws -> Bool, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) rethrows {
    if try value() { PortableAssertions.fail("Expected false. " + message, file: file, line: line) }
}
func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T,
                                 _ message: String = "", file: StaticString = #fileID, line: UInt = #line) rethrows {
    if try a() != b() { PortableAssertions.fail("Values differ. " + message, file: file, line: line) }
}
func XCTAssertLessThan<T: Comparable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T,
                                    _ message: String = "", file: StaticString = #fileID, line: UInt = #line) rethrows {
    if try !(a() < b()) { PortableAssertions.fail("Expected less than. " + message, file: file, line: line) }
}
func XCTAssertGreaterThan<T: Comparable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T,
                                       _ message: String = "", file: StaticString = #fileID, line: UInt = #line) rethrows {
    if try !(a() > b()) { PortableAssertions.fail("Expected greater than. " + message, file: file, line: line) }
}
func XCTAssertThrowsError<T>(_ value: @autoclosure () throws -> T, file: StaticString = #fileID, line: UInt = #line) {
    do { _ = try value(); PortableAssertions.fail("Expected error", file: file, line: line) } catch {}
}
func XCTAssertNoThrow<T>(_ value: @autoclosure () throws -> T, file: StaticString = #fileID, line: UInt = #line) {
    do { _ = try value() } catch { PortableAssertions.fail("Unexpected error: \(error)", file: file, line: line) }
}
