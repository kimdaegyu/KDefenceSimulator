$ErrorActionPreference = "Stop"
# CurrencyShopGui.rbxmx 생성기. 치수는 UIScale 적용 전 디자인 단위(CurrencyShopUIController 의 PANEL 크기와 동일)입니다.
# 고정 문구·상품 이름·수량·가격은 CurrencyShopUIController 가 로컬라이제이션 키와 ShopDataSheet / RewardDataSheet /
# Developer Product 정보로 채웁니다. 여기 Text 는 Studio 미리보기용입니다.
$outPath = Join-Path $PSScriptRoot "CurrencyShopGui.rbxmx"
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
# 버튼·카드 테두리는 텍스트가 아닌 외곽선에 적용되도록 Border 모드로 둡니다.
function BorderStroke([string]$name, [int[]]$c, [double]$thickness, [double]$transparency) {
	Open "UIStroke" $name
	Tok "ApplyStrokeMode" 1
	Rgb "Color" $c
	Num "Thickness" $thickness
	Num "Transparency" $transparency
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
$mint = @(98, 234, 212)
$mintLight = @(200, 255, 245)
$text = @(245, 247, 251)
$muted = @(196, 186, 220)
$dark = @(18, 14, 28)
$ink = @(22, 34, 44)
$gold = @(255, 196, 84)
$stroke = @(16, 12, 26)

A '<roblox version="4">'
Open "ScreenGui" "CurrencyShopGui"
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

# ---------------------------------------------------------------- Panel 640x408
Open "Frame" "Panel"
Anchor 0.5 0.5
Pos 0.5 0 0.5 0
Size 0 640 0 408
Rgb "BackgroundColor3" $tray
Num "BackgroundTransparency" 0
Int "BorderSizePixel" 0
Int "ZIndex" 1
Bool "Active" $true
Bool "AutoLocalize" $false
CloseProps
Corner 16
BorderStroke "UIStroke" $trayStroke 2 0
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
FrameOpen "Header" 0 0 640 44 $null 1 2 $true
Image "GhostLeft" 222 8 28 28 3
Label "TitleLabel" 254 4 132 36 "Shop" 26 800 2 $text 3
Image "GhostRight" 390 8 28 28 3
ButtonOpen "CloseButton" 596 4 38 38 $card 4
Corner 10
BorderStroke "UIStroke" $trayStroke 1.5 0
Image "Icon" 7 7 24 24 5
CloseItem
CloseItem

# 강조: HUD + 버튼으로 연 행의 배경·테두리를 잠깐 밝혔다가 되돌립니다(평소 투명).
function Highlight([string]$name, [double]$y) {
	FrameOpen $name 8 $y 624 172 $mint 1 1 $true
	Corner 12
	BorderStroke "HighlightStroke" $mint 2 1
	CloseItem
}
Highlight "GoldHighlight" 44
Highlight "OrbHighlight" 216

# Gold section strip
FrameOpen "GoldSection" 12 46 616 24 $dark 0.35 2 $true
Corner 8
Image "Icon" 6 2 20 20 3
Label "TitleLabel" 30 0 130 24 "Gold Products" 15 800 0 $text 3
FrameOpen "BalancePill" 166 2 220 20 $dark 0 3 $true
Corner 10
BorderStroke "UIStroke" $trayStroke 1 0
Label "Caption" 8 0 72 20 "Owned Gold" 12 700 0 $muted 4
Image "Icon" 84 2 16 16 4
Label "Value" 104 0 110 20 "0" 14 800 0 $gold 4
CloseItem
CloseItem

FrameOpen "GoldRow" 12 74 616 140 $null 1 2 $true
List 0 0 0 8
CloseItem

# Orb section strip
FrameOpen "OrbSection" 12 218 616 24 $dark 0.35 2 $true
Corner 8
Image "Icon" 6 2 20 20 3
Label "TitleLabel" 30 0 130 24 "Orb Products" 15 800 0 $text 3
FrameOpen "BalancePill" 164 2 448 20 $dark 0 3 $true
Corner 10
BorderStroke "UIStroke" $trayStroke 1 0
Image "Icon" 6 2 16 16 4
Label "FreeCaption" 26 0 64 20 "Free Orbs" 12 700 0 $muted 4
Label "FreeValue" 92 0 70 20 "0 / 0" 13 800 0 $mint 4
FrameOpen "Divider1" 166 4 1 12 $trayStroke 0 4 $true
CloseItem
Label "OwnedCaption" 174 0 64 20 "Owned Orbs" 12 700 0 $muted 4
Label "OwnedValue" 240 0 56 20 "0" 13 800 0 $mint 4
FrameOpen "Divider2" 300 4 1 12 $trayStroke 0 4 $true
CloseItem
Label "ChargeCaption" 308 0 76 20 "Next Free Orb" 12 700 0 $muted 4
Label "ChargeValue" 386 0 58 20 "00:00" 13 800 0 $text 4
CloseItem
CloseItem

FrameOpen "OrbRow" 12 246 616 140 $null 1 2 $true
List 0 0 0 8
CloseItem

Label "FooterLabel" 12 388 616 16 "" 12 600 2 $muted 2

CloseItem
# ---------------------------------------------------------------- /Panel
CloseItem
# ---------------------------------------------------------------- /SafeRoot

# Templates (복제 원본, 화면에 표시하지 않음)
Open "Folder" "Templates"
CloseProps

# 4장 x 148 + 간격 3 x 8 = 행 폭 616
FrameOpen "ProductCard" 0 0 148 140 $card 0 3 $false
Corner 12
BorderStroke "UIStroke" $trayStroke 1.5 0
Label "NameLabel" 4 4 140 18 "" 15 800 2 $text 4
Image "Art" 4 24 140 60 4
Label "AmountLabel" 4 86 140 18 "" 16 800 2 $gold 4
ButtonOpen "BuyButton" 6 106 136 30 $mint 5
Corner 10
BorderStroke "UIStroke" $mintLight 1.5 0
# Robux 기호는 가격 왼쪽, 같은 색. 가격 폭에 맞춰 가운데 정렬합니다.
FrameOpen "PriceRow" 0 0 136 30 $null 1 6 $true
List 0 0 0 4
Open "ImageLabel" "RobuxIcon"
Common 0 0 16 16 $null 1 7 $true
Tok "ScaleType" 3
Int "LayoutOrder" 1
CloseProps
CloseItem
Open "TextLabel" "PriceLabel"
Common 0 0 0 30 $null 1 7 $true
Tok "AutomaticSize" 1
Int "LayoutOrder" 2
Str "Text" "0"
Font 800
Num "TextSize" 17
Rgb "TextColor3" $ink
Tok "TextXAlignment" 2
Tok "TextYAlignment" 1
Bool "TextScaled" $false
Bool "TextWrapped" $false
CloseProps
TextStroke $mintLight 0.4
CloseItem
CloseItem
DarkLabel "StatusLabel" 4 0 128 30 "" 14 800 6
CloseItem
CloseItem

CloseItem
# ---------------------------------------------------------------- /Templates

CloseItem
A '</roblox>'

[System.IO.File]::WriteAllText($outPath, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
Write-Host "Wrote $outPath ($script:n items)"
