import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import org.mauikit.controls as Maui

Item {
    id: applicationRoot
    width: 0
    height: 0
    visible: false

    property var lockWindows: []
    property bool unlocking: false
    property bool authenticationVisible: false
    property bool interfaceReady: lockWindows.length > 0
        && (MockMode || lockWindows.length === ScreenRegistry.screens.length)
    property bool lockSurfacesReady: {
        if (!interfaceReady) {
            return false
        }
        for (var i = 0; i < lockWindows.length; ++i) {
            if (!lockWindows[i].attached) {
                return false
            }
        }
        return true
    }

    Timer {
        id: mockScan
        interval: 2500
        onTriggered: mockAuth.stage = "pin"
    }

    Timer {
        id: mockUnlock
        interval: FadeOutDuration
        onTriggered: Qt.quit()
    }

    QtObject {
        id: mockAuth
        readonly property bool verifying: false
        property string stage: ""
        property string error: ""
        property int attempts: 0
        readonly property bool processing: stage !== ""
        readonly property bool needsInput: stage === "pin" || stage === "password"
        readonly property bool secret: true
        readonly property string fingerprintState: stage === "scan" ? "scan" : ""
        readonly property string prompt: stage === "scan" ? qsTr("Place your finger on the sensor")
            : stage === "pin" ? qsTr("Mock PIN") : stage === "password" ? qsTr("Mock password") : ""

        function start() {
            error = ""
            stage = MockFingerprintReader ? "scan" : "pin"
            if (MockFingerprintReader) mockScan.restart()
        }
        function cancel() {
            mockScan.stop()
            stage = ""
        }
        function reset() {
            cancel()
            attempts = 0
            error = ""
        }
        function respond(answer) {
            if (!needsInput) return
            if (stage === "pin" && answer !== "123456") {
                stage = "password"
            } else if (stage === "password" && answer !== "desklock") {
                stage = ""
                attempts++
                error = qsTr("Incorrect mock password")
            } else {
                applicationRoot.beginUnlock()
                mockUnlock.start()
            }
        }
    }

    function addScreen(screen) {
        if (MockMode && lockWindows.length) return
        for (var i = 0; i < lockWindows.length; ++i) {
            if (lockWindows[i].targetScreen === screen) {
                return
            }
        }
        var window = lockWindowComponent.createObject(applicationRoot, {
            "targetScreen": screen,
            "unlocking": unlocking
        })
        if (window) {
            var windows = lockWindows.slice()
            windows.push(window)
            lockWindows = windows
            if (MockMode) {
                window.showMaximized()
            } else if (SessionLock.supported) {
                window.attachToSessionLock()
            }
        }
    }

    function removeScreen(screen) {
        var windows = []
        for (var i = 0; i < lockWindows.length; ++i) {
            if (lockWindows[i].targetScreen === screen) {
                lockWindows[i].destroy()
            } else {
                windows.push(lockWindows[i])
            }
        }
        lockWindows = windows
    }

    function beginUnlock() {
        if (unlocking) {
            return
        }
        unlocking = true
        for (var i = 0; i < lockWindows.length; ++i) {
            lockWindows[i].unlocking = true
        }
    }

    // Instantiate every MauiKit control before requesting the protocol lock.
    function prepareLockWindows() {
        for (var i = 0; i < ScreenRegistry.screens.length; ++i) {
            addScreen(ScreenRegistry.screens[i])
        }
    }

    Component.onCompleted: prepareLockWindows()

    Connections {
        target: ScreenRegistry

        function onScreenAdded(screen) {
            applicationRoot.addScreen(screen)
        }

        function onScreenRemoved(screen) {
            applicationRoot.removeScreen(screen)
        }
    }

    Connections {
        target: SessionLock

        function onSupportedChanged() {
            for (var i = 0; i < applicationRoot.lockWindows.length; ++i) {
                applicationRoot.lockWindows[i].attachToSessionLock()
            }
        }

        function onLockDenied() {
            Qt.quit()
        }

        function onUnlockAuthorized() {
            applicationRoot.beginUnlock()
        }
    }

    Component {
        id: lockWindowComponent

        Window {
            id: lockWindow
            readonly property var auth: MockMode ? mockAuth : Authentication
            required property var targetScreen
            property bool unlocking: false
            property bool attached: false
            property string clockText: ""
            property string dateText: ""
            property real contentOpacity: 0

            visible: false
            flags: MockMode ? Qt.Window : Qt.FramelessWindowHint
            title: MockMode ? qsTr("Desklock Preview") : ""
            color: "black"
            Maui.Theme.colorSet: Maui.Theme.Window

            function updateClock() {
                var now = new Date()
                var locale = Qt.locale()
                var timeFmt = (typeof TimeFormat !== "undefined") ? TimeFormat : ""
                var formattedTime = timeFmt
                    ? now.toLocaleTimeString(locale, timeFmt)
                    : now.toLocaleTimeString(locale, Locale.ShortFormat)
                formattedTime = formattedTime.replace(locale.amText, "").replace(locale.pmText, "")
                clockText = formattedTime.replace(/\s+/g, " ").trim()

                var dateFmt = (typeof DateFormat !== "undefined") ? DateFormat : ""
                var formattedDate = dateFmt
                    ? now.toLocaleDateString(locale, dateFmt)
                    : now.toLocaleDateString(locale, Locale.LongFormat)

                dateText = LowercaseDate ? formattedDate.toLowerCase() : formattedDate
            }

            function attachToSessionLock() {
                if (attached || !SessionLock.supported) {
                    return
                }
                if (!SessionLock.attachWindow(lockWindow, targetScreen)) {
                    console.error("Could not attach lock surface for", targetScreen.name)
                    return
                }
                attached = true
            }

            function showAuthentication() {
                if (auth.processing) {
                    return
                }
                auth.reset()
                passwordField.text = ""
                applicationRoot.authenticationVisible = true
                auth.start()
                Qt.callLater(function() {
                    (pad.active ? pinField : passwordField).forceActiveFocus()
                })
            }

            function submitCredential() {
                if (!auth.needsInput || !passwordField.text.length) {
                    return
                }
                var credential = passwordField.text
                passwordField.text = ""
                auth.respond(credential)
                credential = ""
            }

            function cancelAuthentication() {
                auth.cancel()
                passwordField.text = ""
                auth.reset()
                applicationRoot.authenticationVisible = false
                Qt.callLater(function() {
                    avatarImage.forceActiveFocus()
                })
            }

            Component.onCompleted: {
                contentOpacity = 0
                updateClock()
            }

            onUnlockingChanged: {
                if (unlocking) {
                    contentOpacity = 0
                }
            }

            onVisibleChanged: {
                if (visible && !unlocking) {
                    contentOpacity = 1
                    Qt.callLater(function() {
                        if (applicationRoot.authenticationVisible) {
                            (pad.active ? pinField : passwordField).forceActiveFocus()
                        } else {
                            avatarImage.forceActiveFocus()
                        }
                    })
                }
            }

            Component.onDestruction: SessionLock.detachWindow(lockWindow)

            Timer {
                interval: 1000
                running: true
                repeat: true
                onTriggered: lockWindow.updateClock()
            }

            ColumnLayout {
                z: 1
                anchors.centerIn: parent
                id: unlockStatus
                visible: lockWindow.unlocking || (applicationRoot.authenticationVisible && lockWindow.auth.verifying)
                spacing: Maui.Style.space.small
                width: authenticationView.width
                Maui.SectionHeader {
                    Layout.fillWidth: true
                    text1: lockWindow.unlocking ? qsTr("Unlocking") : qsTr("Verifying Credentials")
                    text2: lockWindow.unlocking ? qsTr("Returning to your session.")
                                                : qsTr("Checking your sign-in details.")
                }
                ProgressBar {
                    Layout.fillWidth: true
                    indeterminate: unlockStatus.visible
                }
            }

            Item {
                id: lockContent
                anchors.fill: parent
                opacity: lockWindow.contentOpacity

                Behavior on opacity {
                    NumberAnimation {
                        duration: lockWindow.unlocking
                            ? FadeOutDuration : FadeInDuration
                        easing.type: Easing.InOutQuad
                    }
                }

                Maui.Chip {
                    anchors.fill: parent
                    Maui.Theme.colorSet: Maui.Theme.Window
                    color: Maui.Theme.backgroundColor
                    padding: 0
                    spacing: 0
                    hoverEnabled: false
                    enabled: false

                    contentItem: Item {
                        Maui.IconItem {
                            id: wallpaper
                            anchors.fill: parent
                            imageSource: BackgroundImage !== ""
                                ? "file://" + BackgroundImage : ""
                            iconSource: ""
                            imageSizeHint: -1
                            fillMode: Image.PreserveAspectCrop
                            layer.enabled: image.status === Image.Ready
                            layer.effect: MultiEffect {
                                autoPaddingEnabled: false
                                blurEnabled: BlurEnabled && BackgroundBlurRadius > 0
                                blur: Math.min(1.0, BackgroundBlurRadius / 64.0)
                                blurMax: Math.max(32, BackgroundBlurRadius)
                            }
                        }

                        Maui.Chip {
                            anchors.fill: parent
                            anchors.margins: -Maui.Style.radiusV
                            visible: wallpaper.image.status !== Image.Ready
                            Maui.Theme.colorSet: Maui.Theme.Window
                            spacing: 0
                            color: Maui.Theme.backgroundColor
                            hoverEnabled: false
                        }

                        Maui.Chip {
                            anchors.fill: parent
                            anchors.margins: -Maui.Style.radiusV
                            Maui.Theme.colorSet: Maui.Theme.Window
                            spacing: 0
                            color: Maui.Theme.backgroundColor
                            opacity: BackgroundOverlayOpacity
                            visible: OverlayEnabled
                            hoverEnabled: false
                        }
                    }
                }

                ColumnLayout {
                id: clockColumn
                readonly property bool hideClock: authenticationView.compactEntry
                    || (authenticationView.enteringCredentials
                        && y + timeLabel.Layout.preferredHeight + spacing + dateLabel.Layout.preferredHeight >= authenticationView.y)
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.topMargin: Math.max(48, parent.height * 0.08)
                width: Math.min(900, parent.width - Maui.Style.space.big * 2)
                spacing: 12

                Maui.IconLabel {
                    id: timeLabel
                    visible: !clockColumn.hideClock
                    Layout.fillWidth: true
                    Layout.preferredHeight: font.pointSize * 4 / 3 * 1.05
                    Layout.alignment: Qt.AlignHCenter
                    display: ToolButton.TextOnly
                    spacing: 0
                    text: lockWindow.clockText
                    color: Maui.Theme.textColor
                    alignment: Qt.AlignHCenter
                    font.pointSize: 116.25
                    font.weight: Font.Bold
                }

                Maui.IconLabel {
                    id: dateLabel
                    visible: !clockColumn.hideClock
                    Layout.fillWidth: true
                    Layout.preferredHeight: font.pointSize * 4 / 3 * 1.3
                    Layout.alignment: Qt.AlignHCenter
                    display: ToolButton.TextOnly
                    spacing: 0
                    text: lockWindow.dateText
                    color: Maui.Theme.textColor
                    alignment: Qt.AlignHCenter
                    font.pointSize: 18.75
                    font.weight: Font.Light
                }

                Item {
                    Layout.preferredHeight: 16
                }

                Maui.Chip {
                    Layout.alignment: Qt.AlignHCenter
                    visible: ShowBattery && Battery.available
                    enabled: false
                    hoverEnabled: false
                    color: Qt.rgba(0, 0, 0, 0.3)
                    label.font.weight: Font.Medium
                    implicitWidth: batteryIndicatorRow.implicitWidth + Maui.Style.space.medium * 2
                    implicitHeight: batteryIndicatorRow.implicitHeight + Maui.Style.space.small * 2

                    contentItem: RowLayout {
                        id: batteryIndicatorRow
                        spacing: Maui.Style.space.small

                        Maui.Icon {
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16
                            source: Battery.iconName
                            visible: IconMode !== "nerd"
                        }

                        Label {
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16
                            text: "\uf240"
                            font.family: "Symbols Nerd Font"
                            font.pointSize: 12
                            textFormat: Text.PlainText
                            visible: IconMode === "nerd"
                        }

                        Maui.IconLabel {
                            display: ToolButton.TextOnly
                            text: Battery.info
                            font.weight: Font.Medium
                        }
                    }
                }
            }

            ColumnLayout {
                id: avatarView
                anchors.centerIn: parent
                visible: !applicationRoot.authenticationVisible
                spacing: Maui.Style.space.big

                Maui.IconItem {
                    id: avatarImage
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: 150
                    Layout.preferredHeight: 150
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("Unlock as %1").arg(CurrentUser.realName)
                    imageSource: CurrentUser.avatarUrl
                    iconSource: "user-identity"
                    iconSizeHint: 72
                    imageSizeHint: -1
                    imageWidth: 150
                    imageHeight: 150
                    fillMode: Image.PreserveAspectCrop
                    maskRadius: Math.min(width, height) / 2

                    Keys.onPressed: function(event) {
                        if (event.key === Qt.Key_Return
                                || event.key === Qt.Key_Enter
                                || event.key === Qt.Key_Space) {
                            lockWindow.showAuthentication()
                            event.accepted = true
                        }
                    }

                    Connections {
                        target: avatarImage.image

                        function onStatusChanged() {
                            if (avatarImage.image.status === Image.Error
                                    && avatarImage.image.source.toString()
                                        !== "qrc:/icons/user-avatar.svg") {
                                avatarImage.imageSource =
                                    "qrc:/icons/user-avatar.svg"
                            }
                        }
                    }

                    Maui.ShadowedRectangle {
                        anchors.fill: parent
                        anchors.margins: -5
                        z: 2
                        color: "transparent"
                        border.width: 3
                        border.color: Maui.Theme.highlightColor
                        corners.topLeftRadius: width / 2
                        corners.topRightRadius: width / 2
                        corners.bottomLeftRadius: width / 2
                        corners.bottomRightRadius: width / 2
                        opacity: (avatarImage.activeFocus || avatarMouse.containsMouse) ? 1 : 0

                        Behavior on opacity {
                            NumberAnimation {
                                duration: 150
                                easing.type: Easing.InOutQuad
                            }
                        }
                    }

                    MouseArea {
                        id: avatarMouse
                        z: 3
                        anchors.fill: parent
                        enabled: !auth.processing
                            && !lockWindow.unlocking
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPressed: avatarImage.forceActiveFocus()
                        onClicked: lockWindow.showAuthentication()
                    }
                }

                Maui.IconLabel {
                    Layout.alignment: Qt.AlignHCenter
                    display: ToolButton.TextOnly
                    spacing: 0
                    text: CurrentUser.realName
                    color: Maui.Theme.textColor
                    font.weight: Font.Medium
                }
            }

            ColumnLayout {
                id: authenticationView
                readonly property bool enteringCredentials: pinField.visible || passwordField.visible
                readonly property bool compactEntry: enteringCredentials && width >= parent.width - Maui.Style.space.big * 2
                anchors.centerIn: parent
                width: Math.min(400,
                    parent.width - Maui.Style.space.big * 2)
                visible: !lockWindow.unlocking && !auth.verifying && applicationRoot.authenticationVisible && (hasPrompt || auth.error.length > 0)
                readonly property bool hasPrompt: auth.prompt.length > 0
                    && (auth.needsInput || !/^(PIN authentication (is not configured|currently unavailable)|Prihlásenie PINom (nie je aktivované|momentálne nedostupné))$/.test(auth.prompt.trim()))
                spacing: Maui.Style.space.medium

                readonly property string step: !visible || !auth.prompt ? ""
                    : !auth.needsInput ? "instruction" : pad.active ? "pin" : "password"
                onStepChanged: if (step) stepFade.restart()

                NumberAnimation {
                    id: stepFade
                    target: authenticationView
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: Maui.Style.units.longDuration
                    easing.type: Easing.OutCubic
                }

                Maui.SectionHeader {
                    id: promptHeader
                    visible: authenticationView.hasPrompt
                    Layout.fillWidth: true
                    readonly property string fingerprintState: auth.fingerprintState
                    readonly property bool scanInstruction: ["scan", "retry", "center", "remove"].indexOf(fingerprintState) >= 0
                    readonly property bool fingerprintMismatch: fingerprintState === "mismatch"
                    text1: fingerprintMismatch ? qsTr("Fingerprint did not match.")
                        : fingerprintState === "retry" ? qsTr("Try scanning your finger again.")
                        : fingerprintState === "center" ? qsTr("Center your finger on the sensor and try again.")
                        : fingerprintState === "remove" ? qsTr("Lift your finger, then place it on the sensor again.")
                        : fingerprintState === "timeout" ? qsTr("Fingerprint verification timed out.")
                        : fingerprintState === "error" ? qsTr("The fingerprint reader encountered an error.")
                        : scanInstruction ? qsTr("Place your finger on the sensor:")
                        : auth.prompt
                    text2: auth.needsInput ? qsTr("Enter your credentials to continue.")
                        : scanInstruction ? qsTr("Follow the authentication instructions") : ""
                }

                Maui.PasswordField {
                    id: passwordField
                    Layout.fillWidth: true
                    Layout.preferredHeight: Maui.Style.rowHeight
                    visible: auth.needsInput && !pad.active
                    enabled: !lockWindow.unlocking
                    readOnly: !auth.needsInput
                    onVisibleChanged: {
                        clear()
                        if (visible) forceActiveFocus()
                    }
                    echoMode: auth.secret ? TextInput.Password : TextInput.Normal
                    passwordMaskDelay: 0
                    actions: []
                    icon.source: ""
                    inputMethodHints: Qt.ImhHiddenText
                        | Qt.ImhSensitiveData
                        | Qt.ImhNoPredictiveText
                        | Qt.ImhNoAutoUppercase
                    placeholderText: auth.processing
                        || auth.attempts > 0
                        ? "" : qsTr("Enter password")
                    passwordCharacter: "●"
                    selectByMouse: false
                    KeyNavigation.tab: cancelButton
                    KeyNavigation.backtab: cancelButton
                    Maui.Controls.status: auth.error !== ""
                        ? Maui.Controls.Negative : 0

                    Keys.onEscapePressed: function(event) {
                        lockWindow.cancelAuthentication()
                        event.accepted = true
                    }

                    Keys.onDownPressed: function(event) {
                        cancelButton.forceActiveFocus()
                        event.accepted = true
                    }

                    onAccepted: {
                        lockWindow.submitCredential()
                    }
                }

                TextField {
                    id: pinField
                    Layout.fillWidth: true
                    Layout.preferredHeight: Maui.Style.rowHeight
                    visible: pad.active
                    onVisibleChanged: if (visible) forceActiveFocus()
                    horizontalAlignment: TextInput.AlignHCenter
                    echoMode: TextInput.Password
                    passwordMaskDelay: 0
                    passwordCharacter: "●"
                    inputMethodHints: Qt.ImhDigitsOnly | Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                    validator: RegularExpressionValidator { regularExpression: /[0-9]+/ }
                    readonly property bool canSubmit: visible && acceptableInput && auth.needsInput && auth.secret
                    onAccepted: submitPin()
                    function submitPin() {
                        if (!canSubmit) return
                        const answer = text
                        clear()
                        auth.respond(answer)
                    }
                }

                GridLayout {
                    id: pad
                    readonly property bool active: auth.needsInput && auth.secret
                        && /\bpin\b/i.test(auth.prompt)
                    visible: active
                    Layout.alignment: Qt.AlignHCenter
                    columns: 3
                    rowSpacing: Maui.Style.space.big
                    columnSpacing: rowSpacing
                    onVisibleChanged: if (!visible) pinField.clear()

                    Repeater {
                        model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "✓"]
                        Button {
                            required property string modelData
                            Layout.preferredWidth: Maui.Style.rowHeight * 1.5
                            Layout.preferredHeight: Maui.Style.rowHeight * 1.5
                            icon.name: modelData === "⌫" ? "edit-clear" : ""
                            text: modelData === "⌫" ? "" : modelData
                            Accessible.name: modelData === "✓" ? qsTr("Submit PIN")
                                : modelData === "⌫" ? qsTr("Delete digit") : modelData
                            enabled: modelData !== "✓" || pinField.canSubmit
                            onClicked: {
                                if (modelData === "✓") {
                                    pinField.submitPin()
                                } else if (modelData === "⌫") {
                                    pinField.text = pinField.text.slice(0, -1)
                                } else {
                                    pinField.text += modelData
                                }
                            }
                        }
                    }
                }

                Maui.Chip {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 6
                    visible: auth.processing && promptHeader.scanInstruction
                    enabled: false
                    hoverEnabled: false
                    Maui.Theme.colorSet: Maui.Theme.Window
                    color: Maui.Theme.highlightColor
                    spacing: 0

                    SequentialAnimation on opacity {
                        running: auth.processing && promptHeader.scanInstruction
                        loops: Animation.Infinite
                        NumberAnimation {
                            from: 0.35
                            to: 1
                            duration: 450
                        }
                        NumberAnimation {
                            from: 1
                            to: 0.35
                            duration: 450
                        }
                    }
                }

                Canvas {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: Maui.Style.iconSizes.big * 1.2
                    Layout.preferredHeight: Maui.Style.iconSizes.big * 1.2
                    visible: auth.processing && promptHeader.scanInstruction
                    readonly property color ink: Maui.Theme.textColor
                    onInkChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        // Normalized ridge coordinates scale with the theme icon size.
                        ctx.scale(width, height)
                        ctx.strokeStyle = ink
                        ctx.lineWidth = 0.045
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.moveTo(0.14, 0.30)
                        ctx.bezierCurveTo(0.31, 0.04, 0.68, 0.03, 0.86, 0.30)
                        ctx.moveTo(0.09, 0.53)
                        ctx.bezierCurveTo(0.10, 0.14, 0.77, 0.04, 0.89, 0.51)
                        ctx.moveTo(0.12, 0.73)
                        ctx.bezierCurveTo(0.24, 0.58, 0.13, 0.36, 0.43, 0.30)
                        ctx.bezierCurveTo(0.69, 0.24, 0.79, 0.44, 0.81, 0.62)
                        ctx.moveTo(0.22, 0.82)
                        ctx.bezierCurveTo(0.40, 0.63, 0.23, 0.45, 0.46, 0.41)
                        ctx.bezierCurveTo(0.71, 0.36, 0.64, 0.70, 0.84, 0.76)
                        ctx.moveTo(0.32, 0.89)
                        ctx.bezierCurveTo(0.52, 0.69, 0.36, 0.54, 0.49, 0.52)
                        ctx.bezierCurveTo(0.59, 0.51, 0.53, 0.75, 0.74, 0.85)
                        ctx.moveTo(0.49, 0.64)
                        ctx.bezierCurveTo(0.49, 0.78, 0.54, 0.87, 0.63, 0.93)
                        ctx.stroke()
                    }
                }

                Maui.SectionHeader {
                    Layout.fillWidth: true
                    visible: auth.error.length > 0
                    text1: auth.attempts > 0 ? qsTr("Authentication Failed (%1)").arg(auth.attempts)
                                             : qsTr("Authentication Failed")
                    text2: qsTr("%1. Try again or cancel to return to the lock screen.").arg(auth.error.replace(/[.!]$/, ""))
                }

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: Maui.Style.space.small
                    Button {
                        id: unlockButton
                        Layout.preferredWidth: Math.max(implicitWidth, cancelButton.implicitWidth)
                        visible: !auth.processing && auth.error.length > 0
                        onVisibleChanged: if (visible) forceActiveFocus()
                        text: qsTr("Try Again")
                        onClicked: auth.start()
                    }

                    Button {
                        id: cancelButton
                        Layout.preferredWidth: unlockButton.visible ? Math.max(implicitWidth, unlockButton.implicitWidth) : implicitWidth
                        activeFocusOnTab: true
                        text: qsTr("Cancel")
                        KeyNavigation.up: passwordField
                        KeyNavigation.tab: passwordField
                        KeyNavigation.backtab: passwordField
                        Keys.onEscapePressed: function(event) {
                            lockWindow.cancelAuthentication()
                            event.accepted = true
                        }
                        onClicked: lockWindow.cancelAuthentication()
                    }
                }
            }

            Maui.Chip {
                id: mediaCard
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: resourceRow.visible
                    ? resourceRow.top : parent.bottom
                anchors.bottomMargin: resourceRow.visible
                    ? Maui.Style.space.big : 28
                width: Math.min(440,
                    parent.width - Maui.Style.space.big * 2)
                height: 72
                visible: ShowMediaControls && Mpris.available && !authenticationView.compactEntry
                    && !(authenticationView.enteringCredentials && y <= authenticationView.y + authenticationView.height)
                color: Qt.rgba(0, 0, 0, 0.55)
                padding: 8
                spacing: 0
                hoverEnabled: false

                background: Maui.ShadowedRectangle {
                    color: mediaCard.color
                    corners.topLeftRadius: Maui.Style.radiusV
                    corners.topRightRadius: Maui.Style.radiusV
                    corners.bottomLeftRadius: Maui.Style.radiusV
                    corners.bottomRightRadius: Maui.Style.radiusV
                }

                contentItem: RowLayout {
                    spacing: 8

                    Maui.IconItem {
                        Layout.preferredWidth: 56
                        Layout.preferredHeight: 56
                        imageSource: Mpris.artUrl
                        iconSource: "media-album-cover"
                        iconSizeHint: 32
                        imageSizeHint: -1
                        imageWidth: 56
                        imageHeight: 56
                        fillMode: Image.PreserveAspectCrop
                        maskRadius: Maui.Style.radiusV
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 0

                        Maui.IconLabel {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            display: ToolButton.TextOnly
                            spacing: 0
                            text: Mpris.title !== ""
                                ? Mpris.title : qsTr("Unknown track")
                            color: Maui.Theme.textColor
                            font.pointSize: 12
                            font.weight: Font.DemiBold
                            label.elide: Text.ElideRight
                            alignment: Qt.AlignLeft
                        }

                        Maui.IconLabel {
                            Layout.fillWidth: true
                            display: ToolButton.TextOnly
                            spacing: 0
                            text: (Mpris.artist !== ""
                                ? Mpris.artist : Mpris.identity)
                                + " — " + Mpris.timeText
                            color: Maui.Theme.textColor
                            opacity: 0.8
                            font.pointSize: 9
                            label.elide: Text.ElideRight
                        }
                    }

                    ToolSeparator {
                        Layout.preferredHeight:
                            mediaCard.availableHeight / 2
                        Layout.alignment: Qt.AlignVCenter
                        bottomPadding: 10
                        topPadding: 10
                    }

                    Item {
                        Layout.preferredWidth: Math.max(
                            mediaActions.implicitWidth, 120)
                        Layout.fillHeight: true
                        Layout.alignment: Qt.AlignRight | Qt.AlignVCenter

                        Maui.ToolActions {
                            id: mediaActions
                            anchors.centerIn: parent
                            checkable: false
                            autoExclusive: false
                            expanded: true
                            display: ToolButton.IconOnly

                            Action {
                                text: qsTr("Previous")
                                enabled: Mpris.canGoPrevious
                                icon.name: "media-skip-backward"
                                icon.color: Maui.Theme.textColor
                                onTriggered: Mpris.previous()
                            }

                            Action {
                                text: Mpris.playing
                                    ? qsTr("Pause") : qsTr("Play")
                                enabled: Mpris.canControl
                                icon.name: Mpris.playing
                                    ? "media-playback-pause"
                                    : "media-playback-start"
                                icon.color: Maui.Theme.textColor
                                onTriggered: Mpris.playPause()
                            }

                            Action {
                                text: qsTr("Next")
                                enabled: Mpris.canGoNext
                                icon.name: "media-skip-forward"
                                icon.color: Maui.Theme.textColor
                                onTriggered: Mpris.next()
                            }
                        }
                    }
                }
            }

            GridLayout {
                id: resourceRow
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 28
                readonly property real availableWidth: parent.width - Maui.Style.space.big * 2
                readonly property real singleRowWidth: resourceRepeater.count === 3
                    ? resourceRepeater.itemAt(0).implicitWidth + resourceRepeater.itemAt(1).implicitWidth
                      + resourceRepeater.itemAt(2).implicitWidth + columnSpacing * 2 : 0
                readonly property bool wrapNetwork: singleRowWidth > availableWidth
                columns: wrapNetwork ? 2 : 3
                columnSpacing: Maui.Style.space.small
                rowSpacing: columnSpacing
                width: Math.min(availableWidth, implicitWidth)
                visible: ShowSystemMonitor

                Repeater {
                    id: resourceRepeater
                    model: [
                        { icon: "cpu", glyph: "\uf2db", text: qsTr("CPU %1%").arg(SystemMonitor.cpuUsage.toFixed(0)) },
                        { icon: "memory", glyph: "\uefc5", text: qsTr("RAM %1%").arg(SystemMonitor.memoryUsage.toFixed(0)) },
                        { icon: SystemMonitor.networkIconName, glyph: SystemMonitor.networkIconName === "network-wired" ? "\uf0e8" : SystemMonitor.online ? "\uf1eb" : "\uf127", text: SystemMonitor.online
                            ? qsTr("%1  ↓ %2/s  ↑ %3/s").arg(SystemMonitor.interfaceName).arg(SystemMonitor.receiveRateText).arg(SystemMonitor.transmitRateText)
                            : qsTr("Offline") }
                    ]

                    delegate: Maui.Chip {
                        required property var modelData
                        required property int index
                        Layout.columnSpan: index === 2 && resourceRow.wrapNetwork ? 2 : 1
                        Layout.alignment: Qt.AlignHCenter
                        Layout.maximumWidth: index === 2 ? resourceRow.availableWidth
                            : (resourceRow.availableWidth - resourceRow.columnSpacing) / 2
                        enabled: false
                        hoverEnabled: false
                        color: Qt.rgba(0, 0, 0, 0.3)
                        label.font.weight: Font.Medium
                        implicitWidth: indicatorRow.implicitWidth + Maui.Style.space.medium * 2
                        implicitHeight: indicatorRow.implicitHeight + Maui.Style.space.small * 2

                        contentItem: RowLayout {
                            id: indicatorRow
                            spacing: Maui.Style.space.small
                            Maui.Icon {
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                source: modelData.icon
                                visible: IconMode !== "nerd"
                            }
                            Label {
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                text: modelData.glyph
                                font.family: "Symbols Nerd Font"
                                font.pointSize: 12
                                textFormat: Text.PlainText
                                visible: IconMode === "nerd"
                            }
                            Maui.IconLabel {
                                display: ToolButton.TextOnly
                                Layout.fillWidth: true
                                text: modelData.text
                                font.weight: Font.Medium
                            }
                        }
                    }
                }
            }
            }
        }
    }
}
