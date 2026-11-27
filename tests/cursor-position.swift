import CoreGraphics

// Prints the current cursor position. Used by tests/smoke.sh to tell whether
// the mouse was moved by the user during the test.
if let event = CGEvent(source: nil) {
    print("\(event.location.x),\(event.location.y)")
}
