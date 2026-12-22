import QtQuick
import qs.Commons
import qs.Commons as Commons

// Plain-text wrapper enforcing Text.PlainText so untrusted system strings
// (process names, mount paths, interface names, hardware labels) can never
// be interpreted as Qt rich text.
Text {
  textFormat: Text.PlainText
  color: Commons.Color.popups.text
  font.family: Style.font.family
  font.pixelSize: Style.font.body
}
