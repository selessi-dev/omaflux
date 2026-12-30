import QtQuick
import QtQuick.Shapes
import qs.Commons as Commons

// Anti-aliased vector sparkline using QtQuick.Shapes (CurveRenderer with
// automatic fallback to GeometryRenderer on legacy/software backends).
// Static guide hairlines, smooth gradient area fill, and hover scrubbing.
Item {
  id: root

  property var history: []
  property var secondaryHistory: []
  property real maxValue: 100
  property bool autoScale: false
  property real autoScaleFloor: 1024
  property color lineColor: Commons.Color.accent
  property color secondaryColor: Commons.Color.muted
  property color guideColor: Commons.Color.popups.text
  property bool showFill: true
  property bool interactive: true

  readonly property real effectiveMax: {
    if (!autoScale) return Math.max(1, maxValue)
    let peak = autoScaleFloor
    if (history) {
      for (let i = 0; i < history.length; i++) {
        if (history[i] > peak) peak = history[i]
      }
    }
    if (secondaryHistory) {
      for (let i = 0; i < secondaryHistory.length; i++) {
        if (secondaryHistory[i] > peak) peak = secondaryHistory[i]
      }
    }
    return peak * 1.15
  }

  readonly property bool hovering: interactive && hoverArea.containsMouse && history && history.length >= 2
  readonly property int hoveredIndex: {
    if (!hovering || width <= 0) return -1
    const n = history.length
    const idx = Math.round((hoverArea.mouseX / width) * (n - 1))
    return Math.max(0, Math.min(n - 1, idx))
  }
  readonly property real hoveredValue: hoveredIndex >= 0 && hoveredIndex < history.length ? Number(history[hoveredIndex]) : -1
  readonly property real hoveredSecondaryValue: hoveredIndex >= 0 && secondaryHistory && hoveredIndex < secondaryHistory.length
    ? Number(secondaryHistory[hoveredIndex]) : -1

  readonly property real padTop: 2.5
  readonly property real padBottom: 2.0
  readonly property real plotH: Math.max(2, height - padTop - padBottom)

  function yFor(v) {
    const frac = Math.max(0, Math.min(1, Number(v || 0) / effectiveMax))
    return padTop + plotH * (1 - frac)
  }

  function xFor(idx, count) {
    if (count <= 1) return width
    return (idx * width) / (count - 1)
  }

  function buildLinePoints(series) {
    if (!visible || !series || series.length < 2 || width <= 0 || height <= 0) return []
    const n = series.length
    const pts = new Array(n)
    for (let i = 0; i < n; i++) {
      pts[i] = Qt.point(xFor(i, n), yFor(series[i]))
    }
    return pts
  }

  function buildFillPoints(series) {
    if (!visible || !series || series.length < 2 || width <= 0 || height <= 0) return []
    const n = series.length
    const pts = new Array(n + 2)
    const bottomY = height - 1
    pts[0] = Qt.point(0, bottomY)
    for (let i = 0; i < n; i++) {
      pts[i + 1] = Qt.point(xFor(i, n), yFor(series[i]))
    }
    pts[n + 1] = Qt.point(width, bottomY)
    return pts
  }

  readonly property var primaryPoints: buildLinePoints(history)
  readonly property var primaryFillPoints: showFill ? buildFillPoints(history) : []
  readonly property var secondaryPoints: buildLinePoints(secondaryHistory)

  // Time flows left-to-right across all languages.
  LayoutMirroring.enabled: false
  clip: false

  // Static horizontal guide lines — rendered once, never repainted on ticks.
  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    y: Math.round(root.padTop + root.plotH * 0.25)
    height: 1
    color: Qt.rgba(root.guideColor.r, root.guideColor.g, root.guideColor.b, 0.07)
  }
  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    y: Math.round(root.padTop + root.plotH * 0.5)
    height: 1
    color: Qt.rgba(root.guideColor.r, root.guideColor.g, root.guideColor.b, 0.12)
  }
  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    y: Math.round(root.padTop + root.plotH * 0.75)
    height: 1
    color: Qt.rgba(root.guideColor.r, root.guideColor.g, root.guideColor.b, 0.07)
  }

  Shape {
    anchors.fill: parent
    visible: root.primaryPoints.length >= 2
    preferredRendererType: Shape.CurveRenderer

    // Area fill beneath primary sparkline.
    ShapePath {
      strokeWidth: 0
      strokeColor: "transparent"
      fillGradient: LinearGradient {
        x1: 0; y1: 0
        x2: 0; y2: root.height
        GradientStop { position: 0.0; color: Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, root.showFill ? 0.26 : 0.0) }
        GradientStop { position: 1.0; color: Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, 0.0) }
      }
      PathPolyline { path: root.primaryFillPoints }
    }

    // Optional secondary series stroke (e.g. network upload).
    ShapePath {
      strokeWidth: root.secondaryPoints.length >= 2 ? 1.25 : 0
      strokeColor: Qt.rgba(root.secondaryColor.r, root.secondaryColor.g, root.secondaryColor.b, 0.7)
      fillColor: "transparent"
      joinStyle: ShapePath.RoundJoin
      capStyle: ShapePath.RoundCap
      PathPolyline { path: root.secondaryPoints }
    }

    // Primary series stroke.
    ShapePath {
      strokeWidth: 1.75
      strokeColor: root.lineColor
      fillColor: "transparent"
      joinStyle: ShapePath.RoundJoin
      capStyle: ShapePath.RoundCap
      PathPolyline { path: root.primaryPoints }
    }
  }

  // Live endpoint dot at the rightmost sample (hidden while scrubbing).
  Rectangle {
    visible: !root.hovering && root.primaryPoints.length >= 2
    width: 4
    height: 4
    radius: 2
    color: root.lineColor
    x: root.primaryPoints.length >= 2 ? root.primaryPoints[root.primaryPoints.length - 1].x - 2 : 0
    y: root.primaryPoints.length >= 2 ? root.primaryPoints[root.primaryPoints.length - 1].y - 2 : 0
  }

  // Hover scrub cursor hairline + sample dot.
  Rectangle {
    visible: root.hovering && root.hoveredIndex >= 0
    width: 1
    height: parent.height
    x: root.hoveredIndex >= 0 && root.hoveredIndex < root.primaryPoints.length
      ? Math.round(root.primaryPoints[root.hoveredIndex].x) : 0
    color: Qt.rgba(root.guideColor.r, root.guideColor.g, root.guideColor.b, 0.35)
  }

  Rectangle {
    visible: root.hovering && root.hoveredIndex >= 0
    width: 6
    height: 6
    radius: 3
    color: root.lineColor
    border.width: 1
    border.color: Commons.Color.popups.background
    x: root.hoveredIndex >= 0 && root.hoveredIndex < root.primaryPoints.length
      ? root.primaryPoints[root.hoveredIndex].x - 3 : 0
    y: root.hoveredIndex >= 0 && root.hoveredIndex < root.primaryPoints.length
      ? root.primaryPoints[root.hoveredIndex].y - 3 : 0
  }

  MouseArea {
    id: hoverArea
    anchors.fill: parent
    enabled: root.interactive
    hoverEnabled: true
    acceptedButtons: Qt.NoButton
  }
}
