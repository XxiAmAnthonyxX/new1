import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs

FloatingWindow {
	id: root

	title: "LIVE WALLPAPERS"
	visible: false
	color: "transparent"
	width: 920
	height: 640
	minimumSize: Qt.size(920, 640)
	maximumSize: Qt.size(920, 640)

	property bool open: false
	property int selectedIndex: 0
	property string statusText: ""
	property int thumbVersion: 0   // bumped when new thumbs appear → forces Image reload

	// Single source of truth
	readonly property string wallpaperDir: "/mnt/backup/wallpapers"
	readonly property string cacheDir: Quickshell.env("HOME") + "/.cache/quickshell"
	readonly property string thumbDir: cacheDir + "/thumbs"

	ListModel {
		id: fullModel
	}
	ListModel {
		id: filteredModel
	}

	onOpenChanged: {
		visible = open;
		if (open) {
			searchField.text = "";
			statusText = "";
			selectedIndex = 0;
			scanWallpapers();
			searchField.forceActiveFocus();
		}
	}

	function scanWallpapers() {
		fullModel.clear();
		filteredModel.clear();
		statusText = "SCANNING…";
		scanProc.running = true;
	}

	function applyFilter(query) {
		filteredModel.clear();
		const q = query.trim().toLowerCase();
		for (let i = 0; i < fullModel.count; i++) {
			const item = fullModel.get(i);
			if (q === "" || item.name.toLowerCase().includes(q))
				filteredModel.append(item);
		}
		selectedIndex = filteredModel.count > 0 ? 0 : -1;
	}

	function selectCurrent() {
		if (selectedIndex < 0 || selectedIndex >= filteredModel.count)
			return;
		applyWallpaper(filteredModel.get(selectedIndex).path);
	}

	function columnsOfGrid() {
		return 5;
	}

	// Stable thumbnail path based on filename (collisions extremely rare for wallpapers)
	function thumbPathFor(name) {
		const base = name.replace(/\.[^.]+$/, "").replace(/[^a-zA-Z0-9._-]/g, "_");
		return thumbDir + "/" + base + ".jpg";
	}

	function launchThumbGenerator() {
		let content = "";
		for (let i = 0; i < fullModel.count; i++) {
			const item = fullModel.get(i);
			content += item.path + "|" + item.thumb + "\n";
		}

		// Write the queue file using a here-doc (most reliable with Process)
		queueWriter.command = ["sh", "-c", 'cat > "$HOME/.cache/quickshell/thumb_queue.txt" << \'QUEUEDATA\'\n' + content + 'QUEUEDATA'];
		queueWriter.running = true;
	}

	function applyWallpaper(path) {
		statusText = "APPLYING…";

		applyProc.command = ["sh", "-c", 'WP="$1"; ' + 'CACHE="$HOME/.cache/quickshell"; mkdir -p "$CACHE" "$CACHE/thumbs"; ' + 'LOCK="$CACHE/lock_wallpaper.png"; ' + 'CURRENT="$CACHE/current_wallpaper"; ' + 'command -v wal >/dev/null 2>&1 || { echo "wal not found"; exit 1; }; ' + 'command -v mpvpaper >/dev/null 2>&1 || { echo "mpvpaper not found"; exit 1; }; ' +

			// Stop previous live wallpaper
			'pkill -x mpvpaper 2>/dev/null || true; ' + 'sleep 0.15; ' +

			// Extract still frame for lock + pywal
			'if command -v ffmpeg >/dev/null 2>&1; then ' + '  ffmpeg -y -ss 00:00:01 -i "$WP" -frames:v 1 -q:v 2 "$LOCK" >/dev/null 2>&1 ' + '    || ffmpeg -y -i "$WP" -frames:v 1 -q:v 2 "$LOCK" >/dev/null 2>&1; ' + 'elif command -v ffmpegthumbnailer >/dev/null 2>&1; then ' + '  ffmpegthumbnailer -i "$WP" -o "$LOCK" -s 0 -q 8 2>/dev/null; ' + 'else ' + '  echo "ffmpeg required for live themes"; exit 1; ' + 'fi; ' + '[ -f "$LOCK" ] || { echo "frame extract failed"; exit 1; }; ' + 'wal -i "$LOCK" -n -q; ' +

			// Launch mpvpaper on every monitor
			'OPTS="loop panscan=1.0 no-audio hwdec=auto scale=lanczos"; ' + 'MONS=$(hyprctl monitors -j 2>/dev/null | jq -r \'.[].name\' 2>/dev/null); ' + 'if [ -z "$MONS" ]; then MONS="DP-1 HDMI-A-1"; fi; ' + 'for mon in $MONS; do ' + '  setsid mpvpaper -o "$OPTS" "$mon" "$WP" >/dev/null 2>&1 & ' + 'done; ' + 'printf "%s\\n" "$WP" > "$CURRENT"; ' +

			// ── THEME HOOKS (easy to extend) ──────────────────
			'pkill -SIGUSR1 kitty 2>/dev/null || true; ' + 'command -v pywalfox >/dev/null 2>&1 && pywalfox update >/dev/null 2>&1 || true; ' + 'command -v spicetify >/dev/null 2>&1 && spicetify apply >/dev/null 2>&1 || true; ' +
			// 'for f in "$HOME/.config/quickshell/hooks/"*.sh; do [ -x "$f" ] && "$f" >/dev/null 2>&1 || true; done; ' +

			'echo ok', "_", path];
		applyProc.running = true;
	}

	// ------------------------------------------------------------------
	// Fast scan – only lists files (never blocks on ffmpeg)
	// ------------------------------------------------------------------
	Process {
		id: scanProc
		command: ["sh", "-c", 'DIR="/mnt/backup/wallpapers"; ' + '[ -d "$DIR" ] || { echo "DIR_MISSING" >&2; exit 0; }; ' + 'find "$DIR" -type f \\( ' + '  -iname "*.gif" -o -iname "*.mp4" -o -iname "*.webm" -o ' + '  -iname "*.mkv" -o -iname "*.mov" -o -iname "*.avi" ' + '\\) 2>/dev/null | sort']
		stdout: SplitParser {
			onRead: line => {
				const path = line.trim();
				if (!path)
					return;
				const name = path.split("/").pop();
				fullModel.append({
					path: path,
					name: name,
					thumb: root.thumbPathFor(name)
				});
			}
		}
		stderr: StdioCollector {
			onStreamFinished: {
				if (this.text.includes("DIR_MISSING"))
					root.statusText = "DIR MISSING";
			}
		}
		onRunningChanged: {
			if (!running) {
				applyFilter(searchField.text);
				if (fullModel.count > 0) {
					root.statusText = fullModel.count + " FOUND • GENERATING THUMBS…";
					launchThumbGenerator();
				} else if (root.statusText !== "DIR MISSING") {
					root.statusText = "NO FILES";
				}
			}
		}
	}

	// ------------------------------------------------------------------
	// Write queue → then start background thumbnail generator
	// ------------------------------------------------------------------
	Process {
		id: queueWriter
		onRunningChanged: {
			if (!running)
				thumbGenProc.running = true;
		}
	}

	Process {
		id: thumbGenProc
		command: ["sh", "-c", 'CACHE="$HOME/.cache/quickshell"; THUMBDIR="$CACHE/thumbs"; mkdir -p "$THUMBDIR"; ' + 'LIST="$CACHE/thumb_queue.txt"; ' + '[ -f "$LIST" ] || exit 0; ' + 'while IFS="|" read -r path thumb; do ' + '  [ -z "$path" ] && continue; ' + '  [ -f "$thumb" ] && continue; ' + '  if command -v ffmpeg >/dev/null 2>&1; then ' + '    ffmpeg -y -ss 00:00:01 -i "$path" -frames:v 1 -vf "scale=320:-1" -q:v 3 "$thumb" >/dev/null 2>&1 ' + '      || ffmpeg -y -i "$path" -frames:v 1 -vf "scale=320:-1" -q:v 3 "$thumb" >/dev/null 2>&1 || true; ' + '  elif command -v ffmpegthumbnailer >/dev/null 2>&1; then ' + '    ffmpegthumbnailer -i "$path" -o "$thumb" -s 320 -q 5 2>/dev/null || true; ' + '  fi; ' + 'done < "$LIST"; ' + 'rm -f "$LIST"; ' + 'echo THUMBS_DONE']
		stdout: StdioCollector {
			onStreamFinished: {
				if (this.text.trim() === "THUMBS_DONE") {
					root.thumbVersion++;   // force Images to re-check the files
					root.statusText = "READY";
				}
			}
		}
	}

	Process {
		id: applyProc
		stdout: StdioCollector {
			onStreamFinished: {
				const out = this.text.trim();
				if (out === "ok") {
					root.statusText = "THEME UPDATED";
					closeTimer.start();
				} else {
					root.statusText = (out || "FAILED").toUpperCase();
				}
			}
		}
		onRunningChanged: {
			if (!running && root.statusText === "APPLYING…")
				root.statusText = "DONE";
		}
	}

	Timer {
		id: closeTimer
		interval: 500
		onTriggered: { /* stay open */ }
	}

	ChamferPanel {
		id: panel
		anchors.fill: parent

		ColumnLayout {
			anchors.fill: parent
			spacing: 12

			// Header
			Item {
				Layout.fillWidth: true
				height: wallHeader.implicitHeight

				ColumnLayout {
					id: wallHeader
					anchors.left: parent.left
					anchors.right: parent.right
					spacing: 2

					Text {
						text: "LIVE WALLPAPERS"
						color: Theme.accentBright
						font.pixelSize: 15
						font.family: Theme.fontFamily
						font.bold: true
						font.letterSpacing: Theme.fontLetterSpacing
					}
					Text {
						text: {
							let n = filteredModel.count;
							let s = n + " LIVE" + (n !== 1 ? "S" : "") + "  //  VIDEO + GIF";
							if (root.statusText !== "")
								s += "  //  " + root.statusText;
							return s;
						}
						color: Theme.muted
						font.pixelSize: 11
						font.family: Theme.fontFamily
						font.bold: Theme.fontBold
						font.letterSpacing: Theme.fontLetterSpacing
					}
				}

				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.SizeAllCursor
					onPressed: root.startSystemMove()
				}
			}

			// Search
			TextField {
				id: searchField
				Layout.fillWidth: true
				placeholderText: "SEARCH // LIVE WALLPAPER"
				color: Theme.foreground
				font.family: Theme.fontFamily
				font.pixelSize: Theme.fontSize
				font.bold: Theme.fontBold
				font.letterSpacing: Theme.fontLetterSpacing
				placeholderTextColor: Theme.muted

				background: Rectangle {
					color: searchField.activeFocus ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18) : Qt.darker(Theme.background, 1.25)
					radius: 0
				}

				onTextChanged: applyFilter(text)

				Keys.onPressed: event => {
					if (event.key === Qt.Key_Escape) {
						root.open = false;
						event.accepted = true;
					} else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
						root.selectCurrent();
						event.accepted = true;
					} else if (event.key === Qt.Key_Down) {
						root.selectedIndex = Math.min(root.selectedIndex + root.columnsOfGrid(), filteredModel.count - 1);
						event.accepted = true;
					} else if (event.key === Qt.Key_Up) {
						root.selectedIndex = Math.max(root.selectedIndex - root.columnsOfGrid(), 0);
						event.accepted = true;
					} else if (event.key === Qt.Key_Right) {
						root.selectedIndex = Math.min(root.selectedIndex + 1, filteredModel.count - 1);
						event.accepted = true;
					} else if (event.key === Qt.Key_Left) {
						root.selectedIndex = Math.max(root.selectedIndex - 1, 0);
						event.accepted = true;
					}
				}
			}

			// Grid
			GridView {
				id: grid
				Layout.fillWidth: true
				Layout.fillHeight: true
				clip: true
				cellWidth: Math.floor(width / 5)
				cellHeight: Math.floor(height / 5)
				model: filteredModel
				currentIndex: root.selectedIndex
				boundsBehavior: Flickable.StopAtBounds
				ScrollBar.vertical: ScrollBar {
					policy: ScrollBar.AsNeeded
					padding: 2
					contentItem: Rectangle {
						implicitWidth: 6
						radius: 0
						color: Theme.muted
						opacity: parent.hovered || parent.pressed ? 0.9 : 0.55
					}
					background: Rectangle {
						radius: 0
						color: Qt.darker(Theme.background, 1.25)
						opacity: 0.5
					}
				}

				onCurrentIndexChanged: root.selectedIndex = currentIndex

				delegate: Item {
					width: grid.cellWidth
					height: grid.cellHeight
					required property int index
					required property string path
					required property string name
					required property string thumb

					Rectangle {
						anchors.fill: parent
						anchors.margins: 4
						radius: 0
						color: root.selectedIndex === index ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22) : Qt.darker(Theme.background, 1.15)
						clip: true

						// Thumbnail
						Image {
							id: thumbImage
							anchors.fill: parent
							anchors.margins: 2
							// thumbVersion forces reload when files appear on disk
							source: thumb !== "" ? ("file://" + thumb + "?v=" + root.thumbVersion) : ""
							fillMode: Image.PreserveAspectCrop
							asynchronous: true
							cache: true
							sourceSize.width: 320
							sourceSize.height: 220
							visible: status === Image.Ready
						}

						// Placeholder while thumb is missing / loading
						Rectangle {
							anchors.fill: parent
							anchors.margins: 2
							visible: thumbImage.status !== Image.Ready
							color: Qt.darker(Theme.background, 1.35)

							Column {
								anchors.centerIn: parent
								spacing: 6

								Text {
									anchors.horizontalCenter: parent.horizontalCenter
									text: "▶"
									color: Theme.accentBright
									font.pixelSize: 22
									font.family: Theme.fontFamily
								}
								Text {
									anchors.horizontalCenter: parent.horizontalCenter
									text: "LIVE"
									color: Theme.muted
									font.pixelSize: 11
									font.family: Theme.fontFamily
									font.bold: true
									font.letterSpacing: Theme.fontLetterSpacing
								}
							}
						}

						// LIVE badge
						Rectangle {
							anchors.top: parent.top
							anchors.right: parent.right
							anchors.margins: 6
							height: 18
							width: badgeLbl.width + 10
							radius: 0
							color: Qt.rgba(0, 0, 0, 0.65)

							Text {
								id: badgeLbl
								anchors.centerIn: parent
								text: "LIVE"
								color: Theme.accentBright
								font.pixelSize: 9
								font.family: Theme.fontFamily
								font.bold: true
								font.letterSpacing: 1.2
							}
						}

						// Filename
						Rectangle {
							anchors.left: parent.left
							anchors.right: parent.right
							anchors.bottom: parent.bottom
							height: 22
							color: Qt.rgba(0, 0, 0, 0.6)

							Text {
								anchors.fill: parent
								anchors.margins: 4
								text: name
								color: Theme.foreground
								font.pixelSize: 10
								font.family: Theme.fontFamily
								font.bold: Theme.fontBold
								font.letterSpacing: 0.8
								elide: Text.ElideMiddle
								verticalAlignment: Text.AlignVCenter
							}
						}

						MouseArea {
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onEntered: root.selectedIndex = index
							onClicked: root.selectedIndex = index
							onDoubleClicked: root.applyWallpaper(path)
						}
					}
				}

				Text {
					anchors.centerIn: parent
					visible: filteredModel.count === 0
					text: fullModel.count === 0 ? "NO SIGNAL\n// DROP LIVE FILES INTO\n/mnt/backup/wallpapers" : "NO MATCH"
					color: Theme.muted
					horizontalAlignment: Text.AlignHCenter
					font.pixelSize: 13
					font.family: Theme.fontFamily
					font.bold: Theme.fontBold
					font.letterSpacing: Theme.fontLetterSpacing
				}
			}
		}
	}

	IpcHandler {
		target: "wallpaper"
		function open(): void {
			root.open = true;
		}
		function toggle(): void {
			root.open = !root.open;
		}
		function close(): void {
			root.open = false;
		}
		function refresh(): void {
			if (root.open)
				root.scanWallpapers();
		}
	}
}
