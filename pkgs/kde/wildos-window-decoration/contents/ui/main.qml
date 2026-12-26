import QtQuick
import org.kde.kwin.decoration

// Decoração de janela "Wild OS Glass": título escuro translúcido com cantos
// arredondados e botões redondos (chevron baixo, chevron cima, X), casando
// com o tema GTK Wild OS Glass. As cores vêm do esquema de cores do KDE
// (MaterialYou gerado pelo kde-material-you-colors), então acompanham o
// wallpaper.
Decoration {
    id: root

    alpha: true

    readonly property int titleHeight: 40
    readonly property int buttonSize: 28
    readonly property int cornerRadius: 10
    // options.borderColor é a cor de fundo das janelas no esquema do KDE
    // (#221716 no MaterialYouDark), a mesma que o Dolphin/Breeze usa no
    // conteúdo; titleBarColor do KWin é mais clara (e bem mais clara quando
    // inativa), por isso a barra ficava diferente do resto da janela.
    // Mantemos opaco aqui: a transparência de janelas específicas (ex.:
    // Dolphin) vem da regra de opacidade do KWin, aplicada igualmente à
    // decoração e ao cliente.
    readonly property color barColor: options.borderColor
    readonly property color glassColor: barColor
    readonly property color edgeColor: decoration.client.active ? Qt.rgba(1, 1, 1, 0.11) : Qt.rgba(1, 1, 1, 0.05)

    DecorationOptions {
        id: options
        deco: decoration
    }

    Rectangle {
        id: frame
        anchors.fill: parent
        radius: root.cornerRadius
        color: root.glassColor
        border.width: 1
        border.color: root.edgeColor

        // Fio de luz bem sutil no topo, como o brilho da janela de loading.
        Rectangle {
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                leftMargin: 14
                rightMargin: 14
            }
            height: 1
            color: Qt.rgba(1, 1, 1, decoration.client.active ? 0.07 : 0.035)
            visible: !decoration.client.maximized
        }
    }

    Item {
        id: titleBar
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            leftMargin: 1
            rightMargin: 1
        }
        height: root.titleHeight

        Item {
            id: titleRow
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10

            Component.onCompleted: {
                decoration.installTitleItem(titleRow);
            }

            ButtonGroup {
                id: leftButtonGroup
                buttons: options.titleButtonsLeft
                spacing: 5
                explicitSpacer: root.buttonSize
                minimizeButton: minimizeComponent
                maximizeButton: maximizeComponent
                closeButton: closeComponent
                keepAboveButton: keepAboveComponent
                keepBelowButton: keepBelowComponent
                helpButton: helpComponent
                shadeButton: shadeComponent
                allDesktopsButton: allDesktopsComponent
                menuButton: menuComponent
                appMenuButton: appMenuComponent
                anchors {
                    left: parent.left
                    top: parent.top
                    topMargin: (parent.height - root.buttonSize) / 2
                }
            }

            Text {
                id: caption
                anchors {
                    top: parent.top
                    bottom: parent.bottom
                    left: leftButtonGroup.right
                    right: rightButtonGroup.left
                    leftMargin: 10
                    rightMargin: 10
                }
                text: decoration.client.caption
                textFormat: Text.PlainText
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
                color: options.fontColor
                opacity: decoration.client.active ? 0.96 : 0.62
                font: options.titleFont
                renderType: Text.NativeRendering
            }

            ButtonGroup {
                id: rightButtonGroup
                buttons: options.titleButtonsRight
                spacing: 5
                explicitSpacer: root.buttonSize
                minimizeButton: minimizeComponent
                maximizeButton: maximizeComponent
                closeButton: closeComponent
                keepAboveButton: keepAboveComponent
                keepBelowButton: keepBelowComponent
                helpButton: helpComponent
                shadeButton: shadeComponent
                allDesktopsButton: allDesktopsComponent
                menuButton: menuComponent
                appMenuButton: appMenuComponent
                anchors {
                    right: parent.right
                    top: parent.top
                    topMargin: (parent.height - root.buttonSize) / 2
                }
            }
        }
    }

    Component {
        id: minimizeComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonMinimize
            diameter: root.buttonSize
        }
    }
    Component {
        id: maximizeComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonMaximizeRestore
            diameter: root.buttonSize
        }
    }
    Component {
        id: closeComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonClose
            diameter: root.buttonSize
        }
    }
    Component {
        id: keepAboveComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonKeepAbove
            diameter: root.buttonSize
        }
    }
    Component {
        id: keepBelowComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonKeepBelow
            diameter: root.buttonSize
        }
    }
    Component {
        id: helpComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonQuickHelp
            diameter: root.buttonSize
        }
    }
    Component {
        id: shadeComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonShade
            diameter: root.buttonSize
        }
    }
    Component {
        id: allDesktopsComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonOnAllDesktops
            diameter: root.buttonSize
        }
    }
    Component {
        id: menuComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonMenu
            diameter: root.buttonSize
        }
    }
    Component {
        id: appMenuComponent
        WildOSButton {
            buttonType: DecorationOptions.DecorationButtonApplicationMenu
            diameter: root.buttonSize
        }
    }

    Component.onCompleted: {
        borders.setBorders(1);
        borders.setTitle(root.titleHeight);
        maximizedBorders.setAllBorders(0);
        maximizedBorders.setTitle(root.titleHeight);
        padding.setAllBorders(0);
        extendedBorders.setAllBorders(0);
    }
}
