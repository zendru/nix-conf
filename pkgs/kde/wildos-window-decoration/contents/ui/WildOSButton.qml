import QtQuick
import org.kde.kwin.decoration

// Botão redondo escuro com glifos em chevron/X, no estilo da janela de
// loading do Wild OS (e dos botões do Windows 11).
DecorationButton {
    id: button

    property int diameter: 28
    width: diameter
    height: diameter

    visible: {
        if (buttonType === DecorationOptions.DecorationButtonQuickHelp) {
            return decoration.client.providesContextHelp;
        }
        if (buttonType === DecorationOptions.DecorationButtonApplicationMenu) {
            return decoration.client.hasApplicationMenu;
        }
        return true;
    }

    readonly property bool isClose: buttonType === DecorationOptions.DecorationButtonClose
    readonly property bool isMaximize: buttonType === DecorationOptions.DecorationButtonMaximizeRestore
    readonly property bool isMaximized: decoration.client.maximized
    readonly property color glyphColor: {
        var alpha = decoration.client.active ? 0.93 : 0.55;
        if (!enabled) {
            alpha *= 0.45;
        }
        return Qt.rgba(0.95, 0.96, 0.99, alpha);
    }

    Rectangle {
        id: circle
        anchors.centerIn: parent
        width: button.diameter - 2
        height: width
        radius: width / 2
        color: {
            if (button.isClose && button.hovered) {
                return button.pressed ? Qt.rgba(0.66, 0.13, 0.10, 0.96) : Qt.rgba(0.77, 0.17, 0.11, 0.94);
            }
            if (decoration.client.active) {
                if (button.pressed) {
                    return Qt.rgba(1, 1, 1, 0.22);
                }
                if (button.hovered) {
                    return Qt.rgba(1, 1, 1, 0.15);
                }
                return Qt.rgba(1, 1, 1, 0.08);
            }
            if (button.hovered) {
                return Qt.rgba(1, 1, 1, 0.10);
            }
            return Qt.rgba(1, 1, 1, 0.05);
        }
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, decoration.client.active ? 0.06 : 0.03)

        Canvas {
            id: glyph
            anchors.fill: parent
            onPaint: {
                var ctx = getContext("2d");
                ctx.reset();
                const w = width;
                const h = height;
                const cx = w / 2;
                const cy = h / 2;
                ctx.strokeStyle = button.glyphColor;
                ctx.fillStyle = button.glyphColor;
                ctx.lineWidth = 1.7;
                ctx.lineCap = "round";
                ctx.lineJoin = "round";

                if (button.buttonType === DecorationOptions.DecorationButtonMinimize) {
                    // chevron para baixo
                    ctx.beginPath();
                    ctx.moveTo(cx - 4.5, cy - 1.5);
                    ctx.lineTo(cx, cy + 3);
                    ctx.lineTo(cx + 4.5, cy - 1.5);
                    ctx.stroke();
                } else if (button.buttonType === DecorationOptions.DecorationButtonMaximizeRestore) {
                    if (button.isMaximized) {
                        // restaurar: dois chevrons (para baixo em cima, para cima embaixo)
                        ctx.beginPath();
                        ctx.moveTo(cx - 4.5, cy - 1);
                        ctx.lineTo(cx, cy - 5);
                        ctx.lineTo(cx + 4.5, cy - 1);
                        ctx.stroke();
                        ctx.beginPath();
                        ctx.moveTo(cx - 4.5, cy + 4);
                        ctx.lineTo(cx, cy);
                        ctx.lineTo(cx + 4.5, cy + 4);
                        ctx.stroke();
                    } else {
                        // maximizar: chevron para cima
                        ctx.beginPath();
                        ctx.moveTo(cx - 4.5, cy + 1.5);
                        ctx.lineTo(cx, cy - 3);
                        ctx.lineTo(cx + 4.5, cy + 1.5);
                        ctx.stroke();
                    }
                } else if (button.buttonType === DecorationOptions.DecorationButtonClose) {
                    ctx.beginPath();
                    ctx.moveTo(cx - 4.5, cy - 4.5);
                    ctx.lineTo(cx + 4.5, cy + 4.5);
                    ctx.moveTo(cx + 4.5, cy - 4.5);
                    ctx.lineTo(cx - 4.5, cy + 4.5);
                    ctx.stroke();
                } else if (button.buttonType === DecorationOptions.DecorationButtonMenu
                           || button.buttonType === DecorationOptions.DecorationButtonApplicationMenu) {
                    for (var i = -1; i <= 1; ++i) {
                        ctx.beginPath();
                        ctx.arc(cx + i * 5, cy, 1.35, 0, Math.PI * 2);
                        ctx.fill();
                    }
                } else {
                    ctx.beginPath();
                    ctx.arc(cx, cy, 2, 0, Math.PI * 2);
                    ctx.fill();
                }
            }
        }
    }

    Connections {
        target: decoration.client
        function onActiveChanged() {
            glyph.requestPaint();
        }
        function onMaximizedChanged() {
            glyph.requestPaint();
        }
    }
    onHoveredChanged: glyph.requestPaint()
    onPressedChanged: glyph.requestPaint()
    onGlyphColorChanged: glyph.requestPaint()
    Component.onCompleted: glyph.requestPaint()
}
