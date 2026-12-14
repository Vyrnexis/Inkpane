import std/unittest

import ../src/inkpane/desktop/portal

suite "decodeFileUri":
  test "plain path":
    check decodeFileUri("file:///tmp/shot.png") == "/tmp/shot.png"
  test "escaped space":
    check decodeFileUri("file:///tmp/my%20shot.png") == "/tmp/my shot.png"
  test "escaped percent":
    check decodeFileUri("file:///tmp/100%25.png") == "/tmp/100%.png"
  test "literal percent that is not an escape":
    check decodeFileUri("file:///tmp/100%_done.png") == "/tmp/100%_done.png"
    check decodeFileUri("file:///tmp/50%") == "/tmp/50%"
    check decodeFileUri("file:///tmp/%4") == "/tmp/%4"
  test "escape at the very end":
    check decodeFileUri("file:///tmp/a%2E") == "/tmp/a."
  test "not a local file":
    expect PortalError:
      discard decodeFileUri("https://example.com/shot.png")
    expect PortalError:
      discard decodeFileUri("")
