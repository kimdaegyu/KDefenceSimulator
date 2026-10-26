$ErrorActionPreference = "Stop"
# SeasonPassGui.rbxmx 생성기. 치수는 UIScale 적용 전 디자인 단위(SeasonPassLayout 과 동일)입니다.
# 고정 문구는 SeasonPassUIController 가 로컬라이제이션 키로 채웁니다. 여기 Text 는 Studio 미리보기용입니다.
$outPath = Join-Path $PSScriptRoot "SeasonPassGui.rbxmx"
$sb = New-Object System.Text.StringBuilder
$script:n = 0
function NextRef { $script:n++; "R$($script:n)" }
function A([string]$line) { [void]$sb.AppendLine($line) }
function Open([string]$class, [string]$name) {
	$ref = NextRef
	A "	<Item class=`"$class`" referent=`"$ref`">"
	A "		<Properties>"
	A "			<string name=`"Name`">$name</string>"
}
function CloseProps { A "		</Properties>" }
function CloseItem { A "	</Item>" }
function Size([double]$xs, [double]$xo, [double]$ys, [double]$yo) {
	A "			<UDim2 name=`"Size`"><XS>$xs</XS><XO>$xo</XO><YS>$ys</YS><YO>$yo</YO></UDim2>"
}
function Pos([double]$xs, [double]$xo, [double]$ys, [double]$yo) {
	A "			<UDim2 name=`"Position`"><XS>$xs</XS><XO>$xo</XO><YS>$ys</YS><YO>$yo</YO></UDim2>"
}
function Anchor([double]$x, [double]$y) {
	A "			<Vector2 name=`"AnchorPoint`"><X>$x</X><Y>$y</Y></Vector2>"
}
function Rgb([string]$prop, [int[]]$c) {
	$r = $c[0] / 255; $g = $c[1] / 255; $b = $c[2] / 255
	A "			<Color3 name=`"$prop`"><R>$r</R><G>$g</G><B>$b</B></Color3>"
}
function Bool([string]$prop, [bool]$v) { A "			<bool name=`"$prop`">$($v.ToString().ToLower())</bool>" }
function Num([string]$prop, [string]$v) { A "			<float name=`"$prop`">$v</float>" }
function Int([string]$prop, [int]$v) { A "			<int name=`"$prop`">$v</int>" }
function Tok([string]$prop, [int]$v) { A "			<token name=`"$prop`">$v</token>" }
function Str([string]$prop, [string]$v) { A "			<string name=`"$prop`">$v</string>" }
function Font([int]$weight) {
	A "			<Font name=`"FontFace`"><Family><url>rbxasset://fonts/families/BuilderSans.json</url></Family><Weight>$weight</Weight><Style>Normal</Style></Font>"
}
function Corner([int]$px) {
	Open "UICorner" "UICorner"
	A "			<UDim name=`"CornerRadius`"><S>0</S><O>$px</O></UDim>"
	CloseProps
	CloseItem
}
# 버튼 테두리는 텍스트가 아닌 외곽선에 적용되도록 Border 모드로 둡니다.
function BorderStroke([int[]]$c, [double]$thickness) {
	Open "UIStroke" "UIStroke"
	Tok "ApplyStrokeMode" 1
	Rgb "Color" $c
	Num "Thickness" $thickness
	CloseProps
	CloseItem
}
function TextStroke([int[]]$c, [double]$transparency) {
	Open "UIStroke" "TextStroke"
	Tok "ApplyStrokeMode" 0
	Rgb "Color" $c
	Num "Thickness" 1
	Num "Transparency" $transparency
	Tok "LineJoinMode" 0
	CloseProps
	CloseItem
}
function List([int]$fill, [int]$h, [int]$v, [int]$pad) {
	Open "UIListLayout" "UIListLayout"
	Tok "FillDirection" $fill
	Tok "HorizontalAlignment" $h
	Tok "VerticalAlignment" $v
	Tok "SortOrder" 2
	A "			<UDim name=`"Padding`"><S>0</S><O>$pad</O></UDim>"
	CloseProps
	CloseItem
}
function Pad([int]$l, [int]$r, [int]$t, [int]$b) {
	Open "UIPadding" "UIPadding"
	A "			<UDim name=`"PaddingLeft`"><S>0</S><O>$l</O></UDim>"
	A "			<UDim name=`"PaddingRight`"><S>0</S><O>$r</O></UDim>"
	A "			<UDim name=`"PaddingTop`"><S>0</S><O>$t</O></UDim>"
	A "			<UDim name=`"PaddingBottom`"><S>0</S><O>$b</O></UDim>"
	CloseProps
	CloseItem
}

# GuiObject 공통 속성. $bg 가 $null 이면 배경을 숨깁니다.
function Common([double]$x, [double]$y, [double]$w, [double]$h, $bg, [double]$bgT, [int]$z, [bool]$visible) {
	Pos 0 $x 0 $y
	Size 0 $w 0 $h
	if ($null -ne $bg) {
		Rgb "BackgroundColor3" $bg
		Num "BackgroundTransparency" $bgT
	} else {
		Num "BackgroundTransparency" 1
	}
	Int "BorderSizePixel" 0
	Int "ZIndex" $z
	Bool "Visible" $visible
	Bool "AutoLocalize" $false
}

function FrameOpen([string]$name, [double]$x, [double]$y, [double]$w, [double]$h, $bg, [double]$bgT, [int]$z, [bool]$visible) {
	Open "Frame" $name
	Common $x $y $w $h $bg $bgT $z $visible
	CloseProps
}

function Image([string]$name, [double]$x, [double]$y, [double]$w, [double]$h, [int]$z) {
	Open "ImageLabel" $name
	Common $x $y $w $h $null 1 $z $true
	Tok "ScaleType" 3
	CloseProps
	CloseItem
}

# 모든 TextLabel 에 TextStroke(UIStroke)를 붙입니다. xAlign: 0 Left, 1 Right, 2 Center
function Label([string]$name, [double]$x, [double]$y, [double]$w, [double]$h, [string]$text, [int]$size, [int]$weight, [int]$xAlign, [int[]]$color, [int]$z) {
	Open "TextLabel" $name
	Common $x $y $w $h $null 1 $z $true
	Str "Text" $text
	Font $weight
	Num "TextSize" $size
	Rgb "TextColor3" $color
	Tok "TextXAlignment" $xAlign
	Tok "TextYAlignment" 1
	Bool "TextScaled" $false
	Bool "TextWrapped" $true
	Bool "RichText" $false
	CloseProps
	TextStroke $stroke 0.35
	CloseItem
}
function DarkLabel([string]$name, [double]$x, [double]$y, [double]$w, [double]$h, [string]$text, [int]$size, [int]$weight, [int]$z) {
	Open "TextLabel" $name
	Common $x $y $w $h $null 1 $z $true
	Str "Text" $text
	Font $weight
	Num "TextSize" $size
	Rgb "TextColor3" $ink
	Tok "TextXAlignment" 2
	Tok "TextYAlignment" 1
	Bool "TextScaled" $false
	Bool "TextWrapped" $true
	CloseProps
	TextStroke $mintLight 0.4
	CloseItem
}

function ButtonOpen([string]$name, [double]$x, [double]$y, [double]$w, [double]$h, $bg, [int]$z) {
	Open "TextButton" $name
	Common $x $y $w $h $bg 0 $z $true
	Str "Text" ""
	Bool "AutoButtonColor" $true
	Bool "Active" $true
	Bool "Selectable" $true
	CloseProps
}

$tray = @(33, 28, 48)
$trayStroke = @(118, 91, 159)
$card = @(48, 38, 63)
$cardInner = @(41, 33, 58)
$mint = @(98, 234, 212)
$mintLight = @(200, 255, 245)
$mintDark = @(24, 80, 74)
$text = @(245, 247, 251)
$muted = @(196, 186, 220)
$dark = @(18, 14, 28)
$ink = @(22, 34, 44)
$gold = @(255, 196, 84)
$pink = @(232, 72, 150)
$stroke = @(16, 12, 26)
$premium = @(132, 86, 214)

A '<roblox version="4">'
Open "ScreenGui" "SeasonPassGui"
Bool "Enabled" $false
Bool "ResetOnSpawn" $false
Bool "ClipToDeviceSafeArea" $true
Int "DisplayOrder" 26
Tok "ScreenInsets" 2
Tok "ZIndexBehavior" 1
Bool "AutoLocalize" $false
CloseProps

Open "Frame" "SafeRoot"
Pos 0 0 0 0
Size 1 0 1 0
Num "BackgroundTransparency" 1
Int "BorderSizePixel" 0
Bool "AutoLocalize" $false
CloseProps

# ---------------------------------------------------------------- Panel 640x334
Open "Frame" "Panel"
Anchor 0.5 0.5
Pos 0.5 0 0.5 0
Size 0 640 0 334
Rgb "BackgroundColor3" $tray
Num "BackgroundTransparency" 0
Int "BorderSizePixel" 0
Int "ZIndex" 1
Bool "Active" $true
Bool "AutoLocalize" $false
CloseProps
Corner 16
BorderStroke $trayStroke 2
Open "UIScale" "PanelScale"
Num "Scale" 1
CloseProps
CloseItem
Open "UIGradient" "UIGradient"
A "			<ColorSequence name=`"Color`">0 0.243 0.196 0.345 0 1 0.129 0.110 0.188 0 </ColorSequence>"
Num "Rotation" 90
CloseProps
CloseItem

# Header
FrameOpen "Header" 0 0 640 56 $null 1 2 $true
Image "GhostIcon" 10 4 48 48 3
Label "TitleLabel" 62 6 190 28 "Ghost Pass" 24 800 0 $text 3
Label "SubtitleLabel" 62 33 190 18 "Season Pass" 13 600 0 $muted 3

FrameOpen "LevelBox" 258 4 72 48 $null 1 3 $true
Label "LevelCaption" 0 0 72 14 "Level" 12 700 2 $muted 4
FrameOpen "LevelBadge" 18 16 36 30 $premium 0 4 $true
Corner 8
BorderStroke $mint 1.5
Label "LevelValue" 0 0 36 30 "0" 20 800 2 $text 5
CloseItem
CloseItem

FrameOpen "XpBox" 338 10 246 36 $null 1 3 $true
Label "XpLabel" 0 0 170 16 "0 / 0 XP" 13 700 0 $mint 4
Label "PercentLabel" 170 0 76 16 "0%" 13 700 1 $text 4
FrameOpen "XpBar" 0 20 246 12 $dark 0 4 $true
Corner 6
BorderStroke $trayStroke 1
FrameOpen "XpFill" 0 0 0 12 $mint 0 5 $true
Corner 6
CloseItem
CloseItem
CloseItem

ButtonOpen "CloseButton" 596 10 36 36 $card 4
Corner 10
BorderStroke $trayStroke 1.5
Image "Icon" 6 6 24 24 5
CloseItem
CloseItem

# Body: 왼쪽 트랙 구분, 오른쪽 가로 스크롤 트랙, 아래 스크롤 막대 줄(화살표 + 막대)
FrameOpen "Body" 8 58 624 230 $null 1 2 $true

FrameOpen "FreeTrackLabel" 0 30 88 86 $card 0 3 $true
Corner 12
BorderStroke $trayStroke 1.5
Image "Icon" 24 8 40 40 4
Label "Label" 2 50 84 32 "Free" 13 800 2 $text 4
CloseItem

FrameOpen "PaidTrackLabel" 0 120 88 86 $card 0 3 $true
Corner 12
BorderStroke $gold 1.5
Image "Icon" 26 4 36 32 4
Label "Label" 2 36 84 26 "Premium" 13 800 2 $text 4
FrameOpen "StatusPill" 6 64 76 18 $dark 0 4 $true
Corner 9
BorderStroke $trayStroke 1
Image "StatusIcon" 4 2 14 14 5
Label "StatusLabel" 18 0 56 18 "Locked" 12 700 2 $muted 5
CloseItem
CloseItem

# 기본 스크롤 막대는 숨기고 ScrollRow 의 막대를 컨트롤러가 CanvasPosition 에 맞춰 움직입니다.
Open "ScrollingFrame" "Track"
Common 94 0 530 208 $null 1 3 $true
Bool "Active" $true
Bool "ClipsDescendants" $true
Tok "ScrollingDirection" 1
Tok "AutomaticCanvasSize" 1
A "			<UDim2 name=`"CanvasSize`"><XS>0</XS><XO>0</XO><YS>0</YS><YO>0</YO></UDim2>"
Int "ScrollBarThickness" 0
Num "ScrollBarImageTransparency" 1
Tok "HorizontalScrollBarInset" 0
Tok "VerticalScrollBarInset" 0
Tok "ElasticBehavior" 0
CloseProps
List 0 1 1 6
Pad 2 2 0 0
CloseItem

FrameOpen "ScrollRow" 94 210 530 20 $null 1 3 $true
ButtonOpen "LeftArrow" 0 0 28 20 $null 4
Image "Icon" 7 3 14 14 5
CloseItem
FrameOpen "ScrollBar" 32 7 466 6 $dark 0 4 $true
Corner 3
BorderStroke $trayStroke 1
FrameOpen "Thumb" 0 0 466 6 $premium 0 5 $true
Corner 3
CloseItem
CloseItem
ButtonOpen "RightArrow" 502 0 28 20 $null 4
Image "Icon" 7 3 14 14 5
CloseItem
CloseItem

Label "EmptyLabel" 94 80 530 48 "No active season pass" 16 700 2 $muted 4
CloseItem

# Footer
FrameOpen "Footer" 8 292 624 38 $null 1 2 $true
ButtonOpen "PremiumButton" 0 0 160 38 $premium 3
Corner 12
BorderStroke $gold 1.5
Image "Icon" 10 7 24 24 4
Label "Label" 38 0 118 38 "Premium" 15 800 2 $text 4
CloseItem
Label "HintLabel" 168 0 280 38 "" 12 600 2 $muted 3
ButtonOpen "ClaimAllButton" 456 0 168 38 $mint 3
Corner 12
BorderStroke $mintLight 1.5
DarkLabel "Label" 4 2 160 20 "Claim all" 15 800 4
DarkLabel "SubLabel" 4 21 160 15 "" 12 700 4
CloseItem
CloseItem

CloseItem
# ---------------------------------------------------------------- /Panel
CloseItem
# ---------------------------------------------------------------- /SafeRoot

# Templates (복제 원본, 화면에 표시하지 않음)
Open "Folder" "Templates"
CloseProps

# 열 폭은 SeasonPassLayout.COLUMN_WIDTH 와 같아야 합니다. 무료/프리미엄 슬롯은 같은 템플릿이라 단계별 정렬이 같습니다.
function Slot([string]$name, [double]$y) {
	FrameOpen $name 0 $y 92 86 $card 0 2 $true
	Corner 10
	BorderStroke $trayStroke 1.5
	FrameOpen "RewardHost" 22 3 48 48 $null 1 3 $true
	CloseItem
	FrameOpen "ClaimedOverlay" 22 3 48 48 @(0, 0, 0) 0.45 6 $false
	Corner 10
	Image "Check" 8 8 32 32 7
	CloseItem
	Label "NameLabel" 3 51 86 15 "" 12 700 2 $text 4
	Label "InfoLabel" 3 4 86 62 "" 12 700 2 $muted 4
	ButtonOpen "ActionButton" 4 67 84 17 $dark 4
	Corner 6
	BorderStroke $trayStroke 1
	Image "ActionIcon" 3 1 15 15 5
	Label "ActionLabel" 16 0 66 17 "" 12 800 2 $text 5
	CloseItem
	# 슬롯 전체를 누름 영역으로 씁니다(저해상도 폰에서도 충분한 터치 크기). 표시는 ActionButton 이 합니다.
	ButtonOpen "HitArea" 0 0 92 86 $null 8
	CloseItem
	CloseItem
}

FrameOpen "ColumnTemplate" 0 0 92 206 $null 1 2 $false
FrameOpen "Header" 0 0 92 28 $null 1 2 $true
FrameOpen "LineLeft" 0 9 46 3 $trayStroke 0 2 $true
CloseItem
FrameOpen "LineRight" 46 9 46 3 $trayStroke 0 2 $true
CloseItem
FrameOpen "Node" 39 3 14 14 $dark 0 3 $true
Corner 7
BorderStroke $trayStroke 1.5
CloseItem
Label "StepLabel" 0 16 92 14 "Step" 12 800 2 $text 3
# 반복 보상 열 전용: 노드 자리에 달성·수령 횟수를 표시합니다.
Label "RepeatInfoLabel" 0 0 92 14 "" 12 800 2 $mint 3
CloseItem
Slot "FreeSlot" 30
Slot "PaidSlot" 120
CloseItem

# ---------------------------------------------------------------- RewardPopup 560x300
# 컨트롤러가 더 높은 DisplayOrder 의 ScreenGui 로 옮겨, 패스 화면이 닫혀 있어도 표시합니다.
Open "Frame" "RewardPopup"
Anchor 0.5 0.5
Pos 0.5 0 0.5 0
Size 0 560 0 300
Rgb "BackgroundColor3" $tray
Num "BackgroundTransparency" 0
Int "BorderSizePixel" 0
Int "ZIndex" 1
Bool "Active" $true
Bool "Visible" $false
Bool "AutoLocalize" $false
CloseProps
Corner 16
BorderStroke $trayStroke 2
Open "UIScale" "PopupScale"
Num "Scale" 1
CloseProps
CloseItem
Open "UIGradient" "UIGradient"
A "			<ColorSequence name=`"Color`">0 0.318 0.220 0.490 0 1 0.161 0.129 0.243 0 </ColorSequence>"
Num "Rotation" 90
CloseProps
CloseItem

Image "GhostIcon" 20 6 40 40 3
Image "Glow" 180 -10 200 80 2
Label "TitleLabel" 80 4 400 40 "Rewards" 28 800 2 $text 4
ButtonOpen "CloseButton" 514 10 36 36 $card 4
Corner 10
BorderStroke $trayStroke 1.5
Image "Icon" 6 6 24 24 5
CloseItem
FrameOpen "SubtitlePill" 180 46 200 22 $dark 0.2 3 $true
Corner 11
BorderStroke $trayStroke 1
Label "SubtitleLabel" 0 0 200 22 "" 13 700 2 $text 4
CloseItem

FrameOpen "Cards" 24 76 512 140 $null 1 3 $true
List 0 0 1 8
CloseItem
ButtonOpen "PrevButton" 4 128 18 36 $card 4
Corner 6
Image "Icon" 1 10 16 16 5
CloseItem
ButtonOpen "NextButton" 538 128 18 36 $card 4
Corner 6
Image "Icon" 1 10 16 16 5
CloseItem

Label "KindsLabel" 20 219 520 16 "" 12 700 2 $muted 3
FrameOpen "InfoPill" 140 238 280 22 $dark 0.2 3 $true
Corner 11
Image "CheckIcon" 8 3 16 16 4
Label "InfoLabel" 28 0 246 22 "" 12 700 2 $text 4
CloseItem
ButtonOpen "ConfirmButton" 190 264 180 32 $mint 4
Corner 12
BorderStroke $mintLight 1.5
DarkLabel "Label" 0 0 180 32 "OK" 18 800 5
CloseItem

FrameOpen "CardTemplate" 0 0 122 140 $card 0 3 $false
Corner 12
BorderStroke $trayStroke 1.5
FrameOpen "IconHost" 25 8 72 72 $null 1 4 $true
CloseItem
FrameOpen "NewBadge" 76 4 42 18 $pink 0 7 $false
Corner 9
Label "NewLabel" 0 0 42 18 "NEW" 12 800 2 $text 8
CloseItem
Label "NameLabel" 4 82 114 18 "" 13 700 2 $text 5
Label "AmountLabel" 4 99 114 20 "" 17 800 2 $text 5
FrameOpen "TagPill" 11 120 100 16 $mintDark 0 5 $false
Corner 8
BorderStroke $mint 1
Label "TagLabel" 0 0 100 16 "" 12 700 2 $mint 6
CloseItem
CloseItem

CloseItem
# ---------------------------------------------------------------- /RewardPopup

CloseItem
# ---------------------------------------------------------------- /Templates

CloseItem
A '</roblox>'

[System.IO.File]::WriteAllText($outPath, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
Write-Host "Wrote $outPath ($script:n items)"
