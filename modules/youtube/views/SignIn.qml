import QtQuick
import Components

// 240-MWii: how to sign in for Recommended. Google sign-in can't happen on the
// Pi itself (YouTube blocks device sign-in for third-party apps), so the
// account comes from a cookies file exported from a browser on another
// computer and copied to the Pi. Select re-checks for the file.
FocusScope {
    id: signInRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    property var status: youtubeBackend.check_recommended()
    property string message: ""

    focus: true

    component Step: Text {
        width: parent ? parent.width : 0
        wrapMode: Text.WordWrap
        color: root.primaryColor
        font.family: root.globalFont
        font.capitalization: Font.AllUppercase
        font.pixelSize: root.sh * 0.0333333
    }

    function recheck() {
        status = youtubeBackend.check_recommended()
        if (status.signedIn)
            signInRoot.goBack()     // the menu rebuilds with Recommended first
        else
            message = "NO COOKIES FILE FOUND YET"
    }

    Keys.onReturnPressed: recheck()
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        }
    }

    AppBar {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125
        anchors.leftMargin: root.sw * 0.125
        iconSource: moduleRoot.moduleIcon
        title: moduleRoot.moduleName
        subtitle: "Sign In"
    }

    Column {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.22
        anchors.leftMargin: root.sw * 0.125
        width: root.sw * 0.75
        spacing: root.sh * 0.018

        Step {
            text: "1. On your computer, open a private browser window and sign in to youtube.com"
        }
        Step {
            text: "2. Export cookies with the \"Get cookies.txt LOCALLY\" extension, then close the window"
        }
        Step {
            text: "3. Copy the file to this Pi as:"
        }
        Text {
            width: parent.width
            wrapMode: Text.WrapAnywhere
            text: signInRoot.status.cookiesPath || ""
            color: root.accentColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.03
        }
        Step {
            color: root.secondaryColor
            font.pixelSize: root.sh * 0.0291667
            text: "The file works like a password. A second Google account is safest."
        }
        Step {
            visible: !signInRoot.status.ytdlp
            color: root.secondaryColor
            font.pixelSize: root.sh * 0.0291667
            text: "yt-dlp was not found. Please see the wiki to install it."
        }
        Step {
            visible: signInRoot.message !== ""
            color: root.accentColor
            text: signInRoot.message
        }
    }

    // Clickable "check again" button for the pointer
    Rectangle {
        id: checkButton
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: root.sw * 0.125
        anchors.bottomMargin: root.sh * 0.09
        width: checkLabel.implicitWidth + root.sw * 0.04
        height: root.sh * 0.07
        radius: height / 2
        visible: root.tilesUI
        readonly property bool hovered: root.pointerHoverItem === checkButton
        color: hovered ? root.accentColor : "transparent"
        border.width: Math.max(2, root.sh * 0.005)
        border.color: hovered ? root.accentColor : root.tertiaryColor
        function pointerActivate() { signInRoot.recheck() }
        Text {
            id: checkLabel
            anchors.centerIn: parent
            text: "CHECK AGAIN"
            color: checkButton.hovered ? root.surfaceColor : root.primaryColor
            font.family: root.globalFont
            font.pixelSize: root.sh * 0.0333333
        }
    }

    Text {
        text: root.hints.back + ":BACK " + root.hints.select + ":CHECK AGAIN"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }
}
