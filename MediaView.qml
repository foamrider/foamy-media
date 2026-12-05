pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Effects
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "kit"
import "Model.js" as Model

// The popup body: the hero band (the cover as its picture, the track in its
// hero slot), seek, transport, volume, source tabs and the settings page.
// Everything comes from `media` (the Panel, or the preview's mock), so this
// file never touches MPRIS or a process.
//
// Keyboard (one cursor, hover moves it too): Up/Down (j/k) move between
// rows, Left/Right (h/l) move along the transport and source rows and seek
// or change the volume on the slider rows, Enter/Space activate (play/pause
// when nothing has the cursor), s opens Settings, Tab/Shift-Tab switch bar
// panels, Esc closes (or leaves Settings).
PanelKeyCatcher {
  id: view

  required property var media

  readonly property bool editing: media.editingSettings === true
  readonly property bool compact: media.compactPanel === true
  // MultiEffect draws nothing under the software renderer (Omarchy CPU
  // rendering); the panel then keeps its plain surface and square cover.
  readonly property bool effectsAvailable: GraphicsInfo.api !== GraphicsInfo.Software
  // Source brand glyphs come from the bar's (nerd) font, as in the bar.
  readonly property string glyphFamily: media.bar && media.bar.fontFamily ? media.bar.fontFamily : FoamyStyle.monoFamily
  // The cover as the band's picture (Settings → Artwork background).
  readonly property bool pictureShown: media.artBackground === true && media.artSource !== ""
  readonly property bool backdropShown: pictureShown && effectsAvailable

  implicitWidth: FoamyStyle.popupWidth
  implicitHeight: editing ? settingsPage.implicitHeight : main.implicitHeight
  blocked: editing

  function resetView() {
    cursor.reset()
    mainScroll.contentY = 0
  }
  // The row holding a cursor stop, to scroll it into view.
  function rowItem(key) {
    if (key === "settings")
      return band
    if (key === "seek")
      return seekRow
    if (key === "volume")
      return volumeRow
    if (key.indexOf("tab:") === 0 || key === "launch")
      return footer
    return key !== "" ? transport : null
  }
  function keepVisible(item) {
    if (!item || !item.visible)
      return
    var point = item.mapToItem(main, 0, 0)
    if (point.y < mainScroll.contentY)
      mainScroll.contentY = Math.max(0, point.y)
    else if (point.y + item.height > mainScroll.contentY + mainScroll.height)
      mainScroll.contentY = Math.max(0, Math.min(mainScroll.contentHeight - mainScroll.height, point.y + item.height - mainScroll.height))
  }
  onCursorKeyChanged: keepVisible(rowItem(cursorKey))
  Component.onCompleted: resetView()
  Connections {
    target: view.media
    ignoreUnknownSignals: true
    function onOpenedChanged() {
      if (view.media.opened)
        view.resetView()
    }
    // When Settings hides, FoamyPopup gives the keys back to this view.
    function onEditingSettingsChanged() {
      if (view.editing)
        Qt.callLater(function () {
          settingsPage.resetScroll()
          settingsPage.focusBack()
        })
    }
  }

  // ---- Cursor ------------------------------------------------------------
  // Rows of stops, top to bottom; the cursor is an index into the flat list.
  readonly property bool seekShown: media.live === true && media.trackLength > 0
  readonly property bool spotifyTabShown: media.spotifyOpen === true || media.anySourceOpen !== true
  // The footer button shows the selected source, or starts Spotify. YouTube
  // is never started (Panel.launch), so its button only ever shows it.
  readonly property bool launchShows: media.sourceOpen === true || media.sourceKind === "youtube"
  readonly property var rows: {
    var list = [["settings"]]
    if (seekShown)
      list.push(["seek"])
    if (media.live)
      list.push(["shuffle", "previous", "playPause", "next", "loop"])
    if (media.volumeSupported)
      list.push(["volume"])
    var footer = []
    if (spotifyTabShown)
      footer.push("tab:spotify")
    if (media.youtubeOpen)
      footer.push("tab:youtube")
    footer.push("launch")
    list.push(footer)
    return list
  }
  readonly property var stops: [].concat.apply([], rows)
  readonly property string cursorKey: cursor.index >= 0 && cursor.index < stops.length ? stops[cursor.index] : ""

  FoamyCursor {
    id: cursor
    count: view.stops.length
  }

  function hasCursor(key) {
    return cursorKey === key
  }
  function hover(key) {
    var index = stops.indexOf(key)
    if (index >= 0)
      cursor.hover(index)
  }
  function place(key) {
    var index = stops.indexOf(key)
    if (index >= 0)
      cursor.index = index
  }
  function rowOf(key) {
    for (var i = 0; i < rows.length; i++)
      if (rows[i].indexOf(key) >= 0)
        return i
    return -1
  }
  function moveRow(dy) {
    var row = rowOf(cursorKey)
    var target = Math.max(0, Math.min(rows.length - 1, row + dy))
    if (target === row)
      return
    var from = rows[row], to = rows[target]
    // Into the transport row, land on play/pause; otherwise keep the column.
    var column = to.indexOf("playPause") >= 0 && from.length === 1 ? to.indexOf("playPause") : Math.min(to.length - 1, Math.max(0, from.indexOf(cursorKey)))
    place(to[column])
  }
  function moveAlong(dx) {
    var key = cursorKey
    // The timeline, transport and volume keep their physical direction in
    // RTL (see below), while PanelKeyCatcher reports reading order there.
    var physical = view.LayoutMirroring.enabled ? -dx : dx
    if (key === "seek") {
      media.seekBy(physical * 5)
      return
    }
    if (key === "volume") {
      media.setVolume(media.volume + physical * 0.05)
      return
    }
    var row = rows[rowOf(key)]
    var step = row.indexOf("playPause") >= 0 ? physical : dx
    var next = Math.max(0, Math.min(row.length - 1, row.indexOf(key) + step))
    place(row[next])
  }
  function activateStop() {
    var key = cursorKey
    if (key === "settings")
      media.openSettings()
    else if (key === "shuffle")
      media.toggleShuffle()
    else if (key === "previous")
      media.skipPrevious()
    else if (key === "next")
      media.skipNext()
    else if (key === "loop")
      media.cycleLoop()
    else if (key === "tab:spotify")
      media.selectSource("spotify")
    else if (key === "tab:youtube")
      media.selectSource("youtube")
    else if (key === "launch") {
      media.launch()
      media.close()
    } else
      media.playPause()
  }

  onMoveRequested: function (dx, dy) {
    // Any arrow key gives the keys' cursor look (FoamyCursor.byKeys), also
    // one that stops at an edge and leaves the index where the pointer put it.
    cursor.byKeys = true
    if (!cursor.active) {
      place(stops.indexOf("playPause") >= 0 ? "playPause" : stops[0])
      return
    }
    if (dy !== 0)
      moveRow(dy)
    else if (dx !== 0)
      moveAlong(dx)
  }
  onActivateRequested: activateStop()
  onCloseRequested: media.close()
  onTabRequested: function (direction) {
    media.switchPanel(direction)
  }
  onTextKey: function (text, modifiers) {
    if (!cursor.plain(modifiers))
      return
    if (String(text).toLowerCase() === "s")
      media.openSettings()
  }

  // ---- Main view ---------------------------------------------------------
  // The popup is capped by the screen (short screens, large UI scale); the
  // player then scrolls, and the cursor row is kept in view.
  FoamyWheelScroll {
    id: wheel
    target: mainScroll
  }
  Flickable {
    id: mainScroll
    objectName: "mediaMainScroll"
    visible: !view.editing
    anchors.fill: parent
    contentWidth: width
    contentHeight: main.implicitHeight
    clip: true
    interactive: contentHeight > height + 1
    flickableDirection: Flickable.VerticalFlick
    boundsBehavior: Flickable.StopAtBounds
    onContentHeightChanged: contentY = Math.max(0, Math.min(contentY, contentHeight - height))
    onHeightChanged: contentY = Math.max(0, Math.min(contentY, contentHeight - height))
    Controls.ScrollBar.vertical: Controls.ScrollBar {
      policy: Controls.ScrollBar.AsNeeded
    }

    Column {
      id: main
      width: mainScroll.width

      // The hero band: the cover is the band's picture (blurred on the GPU
      // renderer, cover-fitted under the kit scrim otherwise), the title row
      // names the source and its state, the hero slot holds the cover and the
      // track. Without a cover (or with the artwork background off) the band
      // keeps the foamy wash.
      FoamyHeroBand {
        id: band
        width: parent.width
        iconName: "music"
        title: view.media.sourceName
        meta: {
          if (view.media.live)
            return FoamyI18n.t(view.media.playing ? "Playing" : "Paused")
          if (!view.media.sourceOpen)
            return FoamyI18n.t("Not running")
          return view.media.sourceKind === "spotify" ? "" : view.media.openSourceState
        }
        settingsHasCursor: view.hasCursor("settings")
        cursorByKeys: cursor.byKeys
        onSettingsClicked: view.media.openSettings()
        onSettingsHovered: function (hovered) {
          if (hovered)
            view.hover("settings")
        }
        imageSource: view.pictureShown && !view.effectsAvailable ? view.media.artSource : ""
        background: view.backdropShown ? blurredCover : null
        // The blurred cover brings its own scrim, measured against the cover.
        scrim: !view.backdropShown && view.pictureShown

        RowLayout {
          id: coverRow
          Layout.fillWidth: true
          spacing: FoamyStyle.padding

          Rectangle {
            id: cover
            Layout.preferredWidth: Style.space(view.compact ? 72 : 96)
            Layout.preferredHeight: Layout.preferredWidth
            Layout.alignment: Qt.AlignVCenter
            radius: FoamyStyle.radius
            color: FoamyPalette.fieldFill
            layer.enabled: view.effectsAvailable && coverImage.status === Image.Ready
            layer.effect: MultiEffect {
              maskEnabled: true
              maskSource: coverMask
            }

            Image {
              id: coverImage
              anchors.fill: parent
              // Decode only the physical pixels the thumbnail paints.
              sourceSize.width: Math.max(1, Math.ceil(width * Screen.devicePixelRatio))
              sourceSize.height: Math.max(1, Math.ceil(height * Screen.devicePixelRatio))
              fillMode: Image.PreserveAspectCrop
              asynchronous: true
              cache: true
              source: view.media.artSource
              visible: status === Image.Ready
            }
            Text {
              anchors.centerIn: parent
              visible: coverImage.status !== Image.Ready
              text: view.media.sourceIcon
              textFormat: Text.PlainText
              color: view.media.sourceBrandColor
              font.family: view.glyphFamily
              font.pixelSize: FoamyStyle.font.displayLarge
            }
            Item {
              id: coverMask
              anchors.fill: parent
              visible: false
              layer.enabled: view.effectsAvailable
              Rectangle {
                anchors.fill: parent
                radius: cover.radius
                color: "white"
              }  // mask alpha source, never drawn
            }
          }

          ColumnLayout {
            id: metadata
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: FoamyStyle.gapTiny
            Text {
              Layout.fillWidth: true
              text: {
                if (!view.media.live)
                  return view.media.sourceOpen ? view.media.openSourceState : FoamyI18n.t("%1 is not running", view.media.sourceName)
                if (view.media.trackTitle)
                  return view.media.trackTitle
                return view.media.sourceKind === "spotify" && view.media.spotifyWeb ? "" : FoamyI18n.t("Nothing playing")
              }
              textFormat: Text.PlainText
              horizontalAlignment: Text.AlignLeft
              wrapMode: Text.WordWrap
              maximumLineCount: 2
              elide: Text.ElideRight
              color: FoamyPalette.text
              font.family: FoamyStyle.fontFamily
              font.pixelSize: view.compact ? FoamyStyle.font.title : FoamyStyle.font.heading
              font.weight: Font.DemiBold
            }
            Text {
              visible: text !== ""
              Layout.fillWidth: true
              text: view.media.trackArtist
              textFormat: Text.PlainText
              horizontalAlignment: Text.AlignLeft
              maximumLineCount: 1
              elide: Text.ElideRight
              color: FoamyPalette.text
              font.family: FoamyStyle.fontFamily
              font.pixelSize: FoamyStyle.font.body
            }
            Text {
              visible: text !== ""
              Layout.fillWidth: true
              text: view.media.trackAlbum
              textFormat: Text.PlainText
              horizontalAlignment: Text.AlignLeft
              maximumLineCount: 1
              elide: Text.ElideRight
              color: FoamyPalette.secondaryText
              font.family: FoamyStyle.fontFamily
              font.pixelSize: FoamyStyle.font.bodySmall
            }
          }
        }
      }

      Item {
        width: 1
        height: FoamyStyle.gap
      }

      Column {
        id: controls
        x: FoamyStyle.gapLarge
        width: parent.width - FoamyStyle.gapLarge * 2
        spacing: FoamyStyle.gapSmall

        // Playback time, transport and volume keep their physical direction in RTL.
        // The slider rows are cursor stops without a row fill: the cursor
        // rings the thumb (DESIGN.md "Sliders").
        Item {
          id: seekRow
          visible: view.seekShown
          width: parent.width
          height: seekColumn.implicitHeight + FoamyStyle.gap * 2
          LayoutMirroring.enabled: false
          LayoutMirroring.childrenInherit: true
          HoverHandler {
            onHoveredChanged: if (hovered)
              view.hover("seek")
          }
          Column {
            id: seekColumn
            x: FoamyStyle.gap
            y: FoamyStyle.gap
            width: parent.width - FoamyStyle.gap * 2
            spacing: FoamyStyle.gapTiny
            MediaSlider {
              id: seekSlider
              objectName: "mediaSeekSlider"
              width: parent.width
              label: FoamyI18n.t("Position")
              to: Math.max(1, view.media.trackLength)
              stepSize: 5
              current: view.media.trackPosition
              hasCursor: view.hasCursor("seek")
              enabled: view.media.canSeek === true
              onCommitted: function (value) {
                view.media.seekTo(value)
              }
            }
            Item {
              width: parent.width
              height: elapsed.implicitHeight
              Text {
                id: elapsed
                anchors.left: parent.left
                text: Model.formatTime(seekSlider.pressed ? seekSlider.value : view.media.trackPosition)
                textFormat: Text.PlainText
                color: FoamyPalette.secondaryText
                font.family: FoamyStyle.monoFamily
                font.pixelSize: FoamyStyle.font.bodySmall
              }
              Text {
                anchors.right: parent.right
                text: Model.formatTime(view.media.trackLength)
                textFormat: Text.PlainText
                color: FoamyPalette.secondaryText
                font.family: FoamyStyle.monoFamily
                font.pixelSize: FoamyStyle.font.bodySmall
              }
            }
          }
        }

        Row {
          id: transport
          visible: view.media.live === true
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Math.max(FoamyStyle.gap, (controls.width - Style.space(216)) / 4)
          LayoutMirroring.enabled: false
          LayoutMirroring.childrenInherit: true
          MediaControl {
            key: "shuffle"
            glyph: "shuffle"
            toggledOn: view.media.shuffleOn === true
            tooltipText: FoamyI18n.t(view.media.shuffleOn ? "Shuffle on" : "Shuffle off")
            enabled: view.media.shuffleSupported === true
            onClicked: view.media.toggleShuffle()
          }
          MediaControl {
            key: "previous"
            glyph: "skip-back"
            tooltipText: FoamyI18n.t("Previous track")
            enabled: view.media.canGoPrevious === true
            onClicked: view.media.skipPrevious()
          }
          MediaControl {
            key: "playPause"
            accentFilled: enabled && (hasCursor || hovered || (activeFocus && focusable))
            width: Style.space(48)
            height: width
            radius: FoamyStyle.pillRadius(width)
            glyph: view.media.playing ? "pause" : "play"
            iconSize: FoamyStyle.headerIconSize
            foreground: accentFilled ? FoamyPalette.accentInk : FoamyPalette.background
            color: accentFilled ? Commons.Color.accent : FoamyPalette.text
            tooltipText: FoamyI18n.t(view.media.playing ? "Pause" : "Play")
            enabled: view.media.live === true
            onClicked: view.media.playPause()
          }
          MediaControl {
            key: "next"
            glyph: "skip-forward"
            tooltipText: FoamyI18n.t("Next track")
            enabled: view.media.canGoNext === true
            onClicked: view.media.skipNext()
          }
          MediaControl {
            key: "loop"
            glyph: view.media.loopName === "track" ? "repeat-1" : "repeat"
            toggledOn: view.media.loopName !== "off"
            tooltipText: FoamyI18n.t(view.media.loopName === "track" ? "Repeat: track" : view.media.loopName === "playlist" ? "Repeat: playlist" : "Repeat: off")
            enabled: view.media.loopSupported === true
            onClicked: view.media.cycleLoop()
          }
        }

        Item {
          id: volumeRow
          visible: view.media.volumeSupported === true
          width: parent.width
          height: FoamyStyle.rowHeight
          LayoutMirroring.enabled: false
          LayoutMirroring.childrenInherit: true
          HoverHandler {
            onHoveredChanged: if (hovered)
              view.hover("volume")
          }
          FoamyIcon {
            id: volumeIcon
            anchors.left: parent.left
            anchors.leftMargin: FoamyStyle.gap
            anchors.verticalCenter: parent.verticalCenter
            width: FoamyStyle.iconSize
            height: width
            name: view.media.volume < 0.01 ? "volume-x" : "volume-2"
            color: FoamyPalette.secondaryText
          }
          MediaSlider {
            id: volumeSlider
            objectName: "mediaVolumeSlider"
            anchors.left: volumeIcon.right
            anchors.right: volumeText.left
            anchors.leftMargin: FoamyStyle.gapLarge
            anchors.rightMargin: FoamyStyle.gapLarge
            anchors.verticalCenter: parent.verticalCenter
            label: FoamyI18n.t("Volume")
            stepSize: 0.05
            current: view.media.volume
            hasCursor: view.hasCursor("volume")
            onMoved: view.media.setVolume(value)
          }
          Text {
            id: volumeText
            anchors.right: parent.right
            anchors.rightMargin: FoamyStyle.gap
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(34)
            text: FoamyI18n.t("%1%", FoamyI18n.number(Math.round(volumeSlider.value * 100)))
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignRight
            color: FoamyPalette.secondaryText
            font.family: FoamyStyle.monoFamily
            font.pixelSize: FoamyStyle.font.bodySmall
          }
        }
      }

      Item {
        id: footer
        width: parent.width
        height: FoamyStyle.controlHeight + FoamyStyle.gapLarge * 2
        Rectangle {
          // Not under the band's own hairline when there are no controls.
          visible: view.seekShown || view.media.live === true || view.media.volumeSupported === true
          x: FoamyStyle.padding
          y: FoamyStyle.gap
          width: parent.width - FoamyStyle.padding * 2
          height: 1
          color: FoamyPalette.divider
        }
        // The source tabs: a tab list for screen readers. FoamyTabs can't
        // draw the brand glyph or the equalizer, so the row is built here;
        // each tab is one stop of the panel cursor.
        Row {
          anchors.left: parent.left
          anchors.leftMargin: FoamyStyle.gapLarge
          anchors.verticalCenter: parent.verticalCenter
          anchors.verticalCenterOffset: FoamyStyle.gapTiny
          spacing: FoamyStyle.gapSmall
          Accessible.role: Accessible.PageTabList
          SourceTab {
            kind: "spotify"
            visible: view.spotifyTabShown
            enabled: view.media.spotifyOpen === true
            label: "Spotify"
            iconText: "\u{f1bc}"
            accent: view.media.spotifyGreen
            playing: view.media.spotifyPlaying === true
          }
          SourceTab {
            kind: "youtube"
            visible: view.media.youtubeOpen === true
            label: "YouTube"
            iconText: "\u{f16a}"
            accent: view.media.youtubeRed
            playing: view.media.youtubePlaying === true
          }
        }
        FoamyAction {
          anchors.right: parent.right
          anchors.rightMargin: FoamyStyle.gapLarge
          anchors.verticalCenter: parent.verticalCenter
          anchors.verticalCenterOffset: FoamyStyle.gapTiny
          iconName: "external-link"
          foreground: FoamyPalette.secondaryText
          hasCursor: view.hasCursor("launch")
          cursorByKeys: cursor.byKeys
          tooltipText: FoamyI18n.t(view.launchShows ? "Show %1" : "Start %1", view.media.sourceName)
          onHoveredChanged: if (hovered)
            view.hover("launch")
          onClicked: {
            view.media.launch()
            view.media.close()
          }
        }
      }
    }
  }

  // ---- Settings ----------------------------------------------------------
  readonly property alias settingsPage: settingsPage
  readonly property alias band: band
  MediaSettings {
    id: settingsPage
    visible: view.editing
    width: parent.width
    height: parent.height
    media: view.media
  }

  // ---- Blurred cover (GPU renderer) ---------------------------------------
  // The measured cover as the band's picture: blurred hard, desaturated a
  // little and dimmed by its brightness, under a scrim of the theme surface
  // tinted towards the cover at the opacity the cover's brightness calls for
  // (artIntensity). It keeps to the band's rounded top itself.
  Component {
    id: blurredCover
    Item {
      id: backdrop
      // Blurring samples past the edges of its source, so the cover is drawn
      // larger than the band and the mask cuts it back, which puts the fade
      // safely outside. The blur's own padding is drawn beyond the mask on
      // the GPU renderer, so the band's rectangle clips it too: the picture
      // never reaches the progress row below the band.
      clip: true
      readonly property real bleed: Style.space(32)
      readonly property real corner: band.topRadius
      readonly property real scrimStrength: Model.scrimAlpha(view.media.artLuma, view.media.artIntensity)
      readonly property color scrimColor: {
        var base = Commons.Color.popups.background
        if (view.media.artDominant === "")
          return Qt.rgba(base.r, base.g, base.b, scrimStrength)
        var dominant = Qt.color(view.media.artDominant)
        var mixed = Qt.tint(base, Qt.rgba(dominant.r, dominant.g, dominant.b, 0.20))
        return Qt.rgba(mixed.r, mixed.g, mixed.b, scrimStrength)
      }
      Image {
        id: artBlurSource
        anchors.fill: parent
        anchors.margins: -backdrop.bleed
        source: view.media.artSource
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        visible: false
        // A fixed decode size: the blur erases anything finer, and binding
        // it to the item would re-decode whenever the popup resizes.
        sourceSize.width: 384
        sourceSize.height: 384
      }
      MultiEffect {
        anchors.fill: artBlurSource
        source: artBlurSource
        blurEnabled: true
        blur: 1.0
        blurMax: 48
        blurMultiplier: 1.6
        saturation: 0.2
        // Bright patches, not the average, swallow a caption.
        contrast: -0.1
        brightness: Model.artBrightness(view.media.artLuma)
        maskEnabled: true
        maskSource: cornerMask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 0.05
        // A track change cross-fades instead of flashing the theme.
        opacity: artBlurSource.status === Image.Ready ? 1 : 0
        visible: opacity > 0
        Behavior on opacity {
          NumberAnimation {
            duration: FoamyMotion.slow
            easing.type: Easing.OutCubic
          }
        }
      }
      // The band-sized rectangle inside the bleed is the only part that
      // survives; its lower corners meet the body and stay square.
      Item {
        id: cornerMask
        anchors.fill: artBlurSource
        layer.enabled: true
        visible: false
        Rectangle {
          anchors.fill: parent
          anchors.margins: backdrop.bleed
          radius: backdrop.corner
          bottomLeftRadius: 0
          bottomRightRadius: 0
          color: "black" // mask alpha source, never drawn
        }
      }
      Rectangle {
        anchors.fill: parent
        radius: backdrop.corner
        bottomLeftRadius: 0
        bottomRightRadius: 0
        color: backdrop.scrimColor
        Behavior on color {
          ColorAnimation {
            duration: FoamyMotion.slow
            easing.type: Easing.OutCubic
          }
        }
      }
    }
  }

  // ---- Building blocks ---------------------------------------------------
  // Transport buttons: solid glyphs on the foamy action surface, a little
  // larger than a header action. Mode state (shuffle, repeat) stays filled
  // whatever has the cursor.
  component MediaControl: FoamyAction {
    id: control
    property string key: ""
    property string glyph: ""
    property bool toggledOn: false
    property bool accentFilled: toggledOn && enabled
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: Style.space(36)
    height: Style.space(36)
    iconName: ""
    iconSize: FoamyStyle.iconSize + Style.space(3)
    hasCursor: view.hasCursor(key)
    cursorByKeys: cursor.byKeys
    foreground: accentFilled ? FoamyPalette.accentInk : FoamyPalette.secondaryText
    // The cursor shows on a disabled button too (YouTube's shuffle and
    // repeat, a player that cannot skip): the keys still stop there.
    color: accentFilled ? Commons.Color.accent : hasCursor || (hovered && enabled) ? FoamyPalette.hoverFill : "transparent"
    border.width: (activeFocus && focusable) || (hasCursor && cursorByKeys) ? 1 : 0
    // On an accent fill the accent border cannot be seen: use accentInk so
    // focus and keys borders read on the fill inside the button.
    border.color: accentFilled ? FoamyPalette.accentInk : Commons.Color.accent
    onHoveredChanged: if (hovered)
      view.hover(control.key)
    TransportGlyph {
      anchors.centerIn: parent
      width: control.iconSize
      height: width
      name: control.glyph
      color: control.foreground
    }
  }

  // Solid transport glyphs: Lucide's play, pause, skip, shuffle and repeat
  // (ISC, kit/LICENSE-LUCIDE) with filled triangles, bars and arrowheads,
  // drawn like FoamyIcon (inline SVG in the theme colour, same stroke).
  // FoamyIcon only draws outlines; these stay here until the kit has filled
  // variants (kit-issues/round6-media.md).
  component TransportGlyph: Image {
    id: glyph
    property string name: ""
    property color color: FoamyPalette.text
    readonly property var paths: ({
        "play": '<path d="M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z"/>',
        "pause": '<rect x="14" y="3" width="5" height="18" rx="1"/><rect x="5" y="3" width="5" height="18" rx="1"/>',
        "skip-back": '<path d="M17.971 4.285A2 2 0 0 1 21 6v12a2 2 0 0 1-3.029 1.715l-9.997-5.998a2 2 0 0 1-.003-3.432z"/><path d="M3 20V4"/>',
        "skip-forward": '<path d="M21 4v16"/><path d="M6.029 4.285A2 2 0 0 0 3 6v12a2 2 0 0 0 3.029 1.715l9.997-5.998a2 2 0 0 0 .003-3.432z"/>',
        "shuffle": '<path fill="none" d="M2 18h1.973a4 4 0 0 0 3.3-1.7l5.454-8.6a4 4 0 0 1 3.3-1.7H19"/><path fill="none" d="M2 6h1.972a4 4 0 0 1 3.6 2.2"/><path fill="none" d="M19 18h-3.041a4 4 0 0 1-3.3-1.8l-.359-.45"/><path d="M18 14l4 4-4 4z"/><path d="M18 2l4 4-4 4z"/>',
        "repeat": '<path fill="none" d="M3 11v-1a4 4 0 0 1 4-4h11"/><path d="M17 2l4 4-4 4z"/><path fill="none" d="M21 13v1a4 4 0 0 1-4 4H6"/><path d="M7 22l-4-4 4-4z"/>',
        "repeat-1": '<path fill="none" d="M3 11v-1a4 4 0 0 1 4-4h11"/><path d="M17 2l4 4-4 4z"/><path fill="none" d="M21 13v1a4 4 0 0 1-4 4H6"/><path d="M7 22l-4-4 4-4z"/><path fill="none" d="M11 10h1v4"/>'
      })
    visible: name !== ""
    sourceSize.width: Math.ceil(width * 2)
    sourceSize.height: Math.ceil(height * 2)
    fillMode: Image.PreserveAspectFit
    source: name === "" ? "" : "data:image/svg+xml;charset=utf-8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="' + color.toString() + '" stroke="' + color.toString() + '" stroke-width="' + FoamyStyle.iconStroke + '" stroke-linecap="round" stroke-linejoin="round">' + (paths[name] || "") + '</svg>')
  }

  component SourceTab: FoamyCursorSurface {
    id: tab
    required property string kind
    required property string label
    required property string iconText
    required property color accent
    required property bool playing
    readonly property bool selected: view.media.sourceKind === kind
    readonly property string key: "tab:" + kind

    implicitWidth: tabContent.implicitWidth + FoamyStyle.gap * 2
    implicitHeight: FoamyStyle.actionSize
    foreground: FoamyPalette.text
    hasCursor: view.hasCursor(key)
    byKeys: cursor.byKeys
    onHovered: view.hover(key)
    onClicked: if (tab.enabled)
      view.media.selectSource(tab.kind)
    Accessible.role: Accessible.PageTab
    Accessible.name: label
    Accessible.selected: selected

    Row {
      id: tabContent
      anchors.centerIn: parent
      spacing: FoamyStyle.gapSmall
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: tab.iconText
        textFormat: Text.PlainText
        color: tab.accent
        font.family: view.glyphFamily
        font.pixelSize: FoamyStyle.font.title
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: tab.label
        textFormat: Text.PlainText
        color: tab.selected ? FoamyPalette.text : FoamyPalette.secondaryText
        font.family: FoamyStyle.fontFamily
        font.pixelSize: FoamyStyle.font.bodySmall
      }
      Equalizer {
        anchors.verticalCenter: parent.verticalCenter
        visible: view.media.showEqualizer === true
        accent: tab.accent
        playing: tab.playing
        // Only while this popup is open (the body is kept after closing).
        animate: view.media.opened === true && !view.editing
      }
    }
    Rectangle {
      anchors.bottom: parent.bottom
      anchors.horizontalCenter: parent.horizontalCenter
      width: parent.width - FoamyStyle.gap * 2
      height: Style.space(2)
      radius: FoamyStyle.pillRadius(height)
      color: Commons.Color.accent
      visible: tab.selected
    }
  }
}
