$ErrorActionPreference = "Stop"
$outPath = Join-Path $PSScriptRoot "MainDeckScreenGui.rbxmx"
$sb = New-Object System.Text.StringBuilder
$script:n = 0
function NextRef { $script:n++; "R$($script:n)" }
function A([string]$line) { [void]$sb.AppendLine($line) }
function U([string]$hex) {
	$chars = foreach ($h in ($hex -split " ")) { [char]([convert]::ToInt32($h, 16)) }
	-join $chars
}
function Open([string]$class, [string]$name) {
	$ref = NextRef
	A "	<Item class=`"$class`" referent=`"$ref`">"
	A "		<Properties>"
	A "			<string name=`"Name`">$name</string>"
}
function CloseProps { A "		</Properties>" }
function CloseItem { A "	</Item>" }
function UDim2([double]$xs, [double]$xo, [double]$ys, [double]$yo) {
	A "			<UDim2 name=`"Size`"><XS>$xs</XS><XO>$xo</XO><YS>$ys</YS><YO>$yo</YO></UDim2>"
}
function Pos([double]$xs, [double]$xo, [double]$ys, [double]$yo) {
	A "			<UDim2 name=`"Position`"><XS>$xs</XS><XO>$xo</XO><YS>$ys</YS><YO>$yo</YO></UDim2>"
}
function Anchor([double]$x, [double]$y) {
	A "			<Vector2 name=`"AnchorPoint`"><X>$x</X><Y>$y</Y></Vector2>"
}
function Color([string]$prop, [double]$r, [double]$g, [double]$b) {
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
function Stroke([double]$r, [double]$g, [double]$b, [double]$thickness) {
	Open "UIStroke" "UIStroke"
	Color "Color" $r $g $b
	Num "Thickness" $thickness
	Bool "Enabled" $true
	CloseProps
	CloseItem
}
function Aspect([double]$ratio) {
	Open "UIAspectRatioConstraint" "UIAspectRatioConstraint"
	Num "AspectRatio" $ratio
	CloseProps
	CloseItem
}
function TextConstraint([int]$min, [int]$max) {
	Open "UITextSizeConstraint" "UITextSizeConstraint"
	Int "MinTextSize" $min
	Int "MaxTextSize" $max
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

$purpleR = 118/255; $purpleG = 91/255; $purpleB = 159/255
$mintR = 98/255; $mintG = 234/255; $mintB = 212/255
$panelR = 33/255; $panelG = 28/255; $panelB = 48/255
$cardR = 48/255; $cardG = 38/255; $cardB = 63/255
$textR = 245/255; $textG = 247/255; $textB = 251/255
$mutedR = 196/255; $mutedG = 186/255; $mutedB = 220/255
$darkR = 18/255; $darkG = 14/255; $darkB = 28/255

A '<roblox version="4">'
Open "ScreenGui" "MainDeckScreenGui"
Bool "Enabled" $true
Bool "ResetOnSpawn" $false
Bool "ClipToDeviceSafeArea" $true
Int "DisplayOrder" 10
Tok "ScreenInsets" 2
Tok "ZIndexBehavior" 1
Bool "AutoLocalize" $false
CloseProps

# Blocker
Open "TextButton" "OrbBlocker"
Anchor 0 0
Pos 0 0 0 0
UDim2 1 0 1 0
Color "BackgroundColor3" 0 0 0
Num "BackgroundTransparency" 1
Str "Text" ""
Bool "AutoButtonColor" $false
Bool "Visible" $false
Bool "Modal" $true
Bool "Active" $true
Int "ZIndex" 5
Bool "AutoLocalize" $false
CloseProps
CloseItem

# Left menu
Open "Frame" "LeftMenuFrame"
Anchor 0 0.5
Pos 0 16 0.45 0
UDim2 0 240 0 294
Num "BackgroundTransparency" 1
Int "ZIndex" 3
CloseProps
List 1 0 0 10
function MenuButton([string]$name, [string]$label, [int]$order) {
	Open "ImageButton" $name
	UDim2 1 0 0 64
	Int "LayoutOrder" $order
	Color "BackgroundColor3" $cardR $cardG $cardB
	Bool "AutoButtonColor" $true
	Bool "Active" $true
	Bool "AutoLocalize" $false
	CloseProps
	Corner 16
	Stroke $purpleR $purpleG $purpleB 1.5
	Open "ImageLabel" "Icon"
	Anchor 0 0.5
	Pos 0 12 0.5 0
	UDim2 0 40 0 40
	Num "BackgroundTransparency" 1
	Tok "ScaleType" 3
	Bool "AutoLocalize" $false
	CloseProps
	CloseItem
	Open "TextLabel" "Label"
	Anchor 0 0.5
	Pos 0 60 0.5 0
	UDim2 1 -96 0 32
	Num "BackgroundTransparency" 1
	Str "Text" $label
	Color "TextColor3" $textR $textG $textB
	Tok "TextXAlignment" 0
	Tok "TextYAlignment" 1
	Bool "TextScaled" $true
	Font 700
	Bool "AutoLocalize" $false
	CloseProps
	TextConstraint 14 22
	CloseItem
	Open "ImageLabel" "Chevron"
	Anchor 1 0.5
	Pos 1 -14 0.5 0
	UDim2 0 18 0 18
	Num "BackgroundTransparency" 1
	Tok "ScaleType" 3
	Bool "AutoLocalize" $false
	CloseProps
	CloseItem
	Open "Frame" "Badge"
	Anchor 1 0
	Pos 0 36 0 8
	UDim2 0 12 0 12
	Color "BackgroundColor3" 0.95 0.25 0.3
	Bool "Visible" $false
	Int "ZIndex" 4
	CloseProps
	Corner 6
	CloseItem
	CloseItem
}
MenuButton "DeckButton" (U "C720 B2DB 0020 00B7 0020 B371") 1
MenuButton "SummonButton" (U "C18C D658") 2
MenuButton "PassButton" (U "D328 C2A4") 3
Open "Frame" "ShortcutRow"
UDim2 1 0 0 72
Int "LayoutOrder" 4
Num "BackgroundTransparency" 1
Bool "AutoLocalize" $false
CloseProps
List 0 0 0 12
function ShortcutButton([string]$name, [string]$label, [int]$order) {
	Open "Frame" "$($name)Slot"
	UDim2 0 72 0 72
	Int "LayoutOrder" $order
	Num "BackgroundTransparency" 1
	Bool "AutoLocalize" $false
	CloseProps
	Open "ImageButton" $name
	Pos 0 16 0 0
	UDim2 0 40 0 40
	Color "BackgroundColor3" $cardR $cardG $cardB
	Num "BackgroundTransparency" 0.15
	Bool "AutoButtonColor" $true
	Bool "Active" $true
	Bool "AutoLocalize" $false
	CloseProps
	Open "UICorner" "UICorner"
	A "			<UDim name=`"CornerRadius`"><S>0.5</S><O>0</O></UDim>"
	CloseProps
	CloseItem
	Aspect 1
	Stroke $purpleR $purpleG $purpleB 1.5
	Open "ImageLabel" "Icon"
	Anchor 0.5 0.5
	Pos 0.5 0 0.5 0
	UDim2 0 22 0 22
	Num "BackgroundTransparency" 1
	Tok "ScaleType" 3
	Bool "AutoLocalize" $false
	CloseProps
	CloseItem
	Open "TextLabel" "Label"
	Pos 0 -16 0 40
	UDim2 0 72 0 22
	Num "BackgroundTransparency" 1
	Str "Text" $label
	Color "TextColor3" $textR $textG $textB
	Tok "TextXAlignment" 2
	Tok "TextYAlignment" 0
	Bool "TextScaled" $false
	Num "TextSize" 18
	Bool "TextWrapped" $false
	Tok "TextTruncate" 0
	Font 700
	Bool "AutoLocalize" $false
	CloseProps
	Open "UIStroke" "TextStroke"
	Tok "ApplyStrokeMode" 0
	Color "Color" 0 0 0
	Num "Thickness" 1
	Num "Transparency" 0.35
	CloseProps
	CloseItem
	CloseItem
	CloseItem
	CloseItem
}
ShortcutButton "ArenaButton" "Arena" 1
ShortcutButton "PartyButton" "Party" 2
ShortcutButton "TitleButton" "Title" 3
CloseItem
CloseItem

# Top bar
Open "Frame" "TopBar"
Anchor 1 0
Pos 1 -16 0 12
UDim2 0 560 0 56
Num "BackgroundTransparency" 1
Int "ZIndex" 6
CloseProps
List 0 2 0 8
function PlusButton {
	Open "ImageButton" "PlusButton"
	UDim2 0 48 0 48
	Int "LayoutOrder" 2
	Color "BackgroundColor3" $mintR $mintG $mintB
	Bool "AutoButtonColor" $true
	Bool "Active" $true
	Bool "AutoLocalize" $false
	CloseProps
	Corner 14
	CloseItem
}
Open "Frame" "OrbChip"
UDim2 0 210 1 0
Int "LayoutOrder" 1
Num "BackgroundTransparency" 1
CloseProps
List 0 0 0 8
Open "ImageButton" "ToggleButton"
UDim2 0 150 0 48
Int "LayoutOrder" 1
Color "BackgroundColor3" $cardR $cardG $cardB
	Bool "AutoButtonColor" $true
Bool "Active" $true
Bool "AutoLocalize" $false
CloseProps
Corner 16
Stroke $purpleR $purpleG $purpleB 1.5
Open "ImageLabel" "Icon"
Anchor 0 0.5
Pos 0 10 0.5 0
UDim2 0 32 0 32
Num "BackgroundTransparency" 1
Tok "ScaleType" 3
CloseProps
CloseItem
Open "TextLabel" "AmountLabel"
Anchor 0 0.5
Pos 0 48 0.5 0
UDim2 1 -78 0 28
Num "BackgroundTransparency" 1
Str "Text" "..."
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 0
Bool "TextScaled" $true
Font 800
Bool "AutoLocalize" $false
CloseProps
TextConstraint 14 22
CloseItem
Open "ImageLabel" "Arrow"
Anchor 1 0.5
Pos 1 -10 0.5 0
UDim2 0 16 0 16
Num "BackgroundTransparency" 1
Tok "ScaleType" 3
CloseProps
CloseItem
CloseItem
PlusButton
CloseItem

Open "Frame" "GoldInfoFrame"
UDim2 0 230 1 0
Int "LayoutOrder" 2
Num "BackgroundTransparency" 1
CloseProps
List 0 0 0 8
Open "Frame" "GoldChip"
UDim2 0 170 0 48
Int "LayoutOrder" 1
Color "BackgroundColor3" $cardR $cardG $cardB
CloseProps
Corner 16
Stroke $purpleR $purpleG $purpleB 1.5
Open "ImageLabel" "Icon"
Anchor 0 0.5
Pos 0 10 0.5 0
UDim2 0 32 0 32
Num "BackgroundTransparency" 1
Tok "ScaleType" 3
CloseProps
CloseItem
Open "TextLabel" "AmountLabel"
Anchor 0 0.5
Pos 0 48 0.5 0
UDim2 1 -58 0 28
Num "BackgroundTransparency" 1
Str "Text" "..."
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 0
Bool "TextScaled" $true
Font 800
Bool "AutoLocalize" $false
CloseProps
TextConstraint 14 22
CloseItem
CloseItem
PlusButton
CloseItem

Open "ImageButton" "SettingsButton"
UDim2 0 48 0 48
	Int "LayoutOrder" 3
	Color "BackgroundColor3" $cardR $cardG $cardB
Bool "AutoButtonColor" $true
Bool "Active" $true
Bool "AutoLocalize" $false
CloseProps
Corner 14
Stroke $purpleR $purpleG $purpleB 1.5
Open "ImageLabel" "Icon"
Anchor 0.5 0.5
Pos 0.5 0 0.5 0
UDim2 0 28 0 28
Num "BackgroundTransparency" 1
Tok "ScaleType" 3
CloseProps
CloseItem
CloseItem
CloseItem

# Orb detail
Open "Frame" "OrbDetail"
Anchor 1 0
Pos 1 -16 0 76
UDim2 0 320 0 236
Color "BackgroundColor3" $panelR $panelG $panelB
Bool "Visible" $false
Int "ZIndex" 20
Bool "Active" $true
CloseProps
Corner 16
Stroke $purpleR $purpleG $purpleB 1.5
Pad 16 16 12 12
Open "TextLabel" "Title"
Pos 0 0 0 0
UDim2 1 -36 0 28
Num "BackgroundTransparency" 1
Str "Text" (U "C624 BE0C 0020 C0C1 C138")
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 0
Bool "TextScaled" $true
Font 800
Bool "AutoLocalize" $false
CloseProps
TextConstraint 16 22
CloseItem
Open "ImageButton" "CloseButton"
Anchor 1 0
Pos 1 0 0 0
UDim2 0 32 0 32
Color "BackgroundColor3" $cardR $cardG $cardB
	Bool "AutoButtonColor" $true
Bool "Active" $true
Int "ZIndex" 2
CloseProps
Corner 10
CloseItem
function DetailRow([string]$key, [string]$label, [string]$value, [int]$y, [string]$hint) {
	Open "TextLabel" "$key`Label"
	Pos 0 0 0 $y
	UDim2 0.55 0 0 24
	Num "BackgroundTransparency" 1
	Str "Text" $label
	Color "TextColor3" $textR $textG $textB
	Tok "TextXAlignment" 0
	Bool "TextScaled" $true
	Font 600
	Bool "AutoLocalize" $false
	CloseProps
	TextConstraint 13 18
	CloseItem
	Open "TextLabel" "$key`Value"
	Anchor 1 0
	Pos 1 0 0 $y
	UDim2 0.45 0 0 24
	Num "BackgroundTransparency" 1
	Str "Text" $value
	Color "TextColor3" $mintR $mintG $mintB
	Tok "TextXAlignment" 1
	Bool "TextScaled" $true
	Font 800
	Bool "AutoLocalize" $false
	CloseProps
	TextConstraint 13 18
	CloseItem
	if ($hint -ne "") {
		Open "TextLabel" "$key`Hint"
		Pos 0 0 0 ($y + 22)
		UDim2 1 0 0 16
		Num "BackgroundTransparency" 1
		Str "Text" $hint
		Color "TextColor3" $mutedR $mutedG $mutedB
		Tok "TextXAlignment" 0
		Bool "TextScaled" $true
		Font 500
		Bool "AutoLocalize" $false
		CloseProps
		TextConstraint 11 14
		CloseItem
	}
}
DetailRow "Free" (U "BB34 B8CC 0020 C624 BE0C") "..." 44 ""
DetailRow "Paid" (U "BCF4 C720 0020 C624 BE0C") "..." 84 (U "AD6C B9E4 00B7 BCF4 C0C1 C73C B85C 0020 D68D B4DD")
DetailRow "Charge" (U "B2E4 C74C 0020 BB34 B8CC 0020 CDA9 C804") "..." 140 ""
Open "TextLabel" "Footer"
Anchor 0.5 1
Pos 0.5 0 1 0
UDim2 1 0 0 20
Num "BackgroundTransparency" 1
Str "Text" (U "BB34 B8CC 0020 C624 BE0C BD80 D130 0020 C0AC C6A9 B429 B2C8 B2E4")
Color "TextColor3" $mutedR $mutedG $mutedB
Tok "TextXAlignment" 2
Bool "TextScaled" $true
Font 500
Bool "AutoLocalize" $false
CloseProps
TextConstraint 11 14
CloseItem
CloseItem

# Bottom deck
Open "Frame" "MainDeckUI"
Anchor 0.5 1
Pos 0.5 0 1 -16
UDim2 0 640 0 128
Color "BackgroundColor3" $panelR $panelG $panelB
Int "ZIndex" 3
CloseProps
Corner 18
Stroke $purpleR $purpleG $purpleB 1.5
Pad 12 12 8 8
List 1 0 0 6
Open "Frame" "ExpGaugeContainer"
UDim2 1 0 0 28
Int "LayoutOrder" 1
Num "BackgroundTransparency" 1
CloseProps
Open "TextLabel" "LevelLabel"
Anchor 0 0.5
Pos 0 0 0.5 0
UDim2 0.34 0 1 0
Num "BackgroundTransparency" 1
Str "Text" (U "D0C0 C6CC 0020 D2F0 C5B4 0020 0031")
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 0
Bool "TextScaled" $true
Font 700
Bool "AutoLocalize" $false
CloseProps
TextConstraint 12 18
CloseItem
Open "Frame" "ExpBackground"
Anchor 0.5 0.5
Pos 0.5 0 0.5 0
UDim2 0.3 0 0 10
Color "BackgroundColor3" $darkR $darkG $darkB
CloseProps
Corner 5
Open "Frame" "ExpFill"
Anchor 0 0.5
Pos 0 0 0.5 0
UDim2 0 0 1 0
Color "BackgroundColor3" $mintR $mintG $mintB
CloseProps
Corner 5
CloseItem
CloseItem
Open "TextLabel" "ExpLabel"
Anchor 1 0.5
Pos 1 0 0.5 0
UDim2 0.28 0 1 0
Num "BackgroundTransparency" 1
Str "Text" "0 / 1"
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 1
Bool "TextScaled" $true
Font 700
Bool "AutoLocalize" $false
CloseProps
TextConstraint 12 18
CloseItem
CloseItem
Open "Frame" "UnitSlotContainer"
UDim2 1 0 0 78
Int "LayoutOrder" 2
Num "BackgroundTransparency" 1
CloseProps
List 0 0 0 8
for ($i = 1; $i -le 8; $i++) {
	Open "Frame" "UnitSlot_$i"
	UDim2 0 68 0 68
	Int "LayoutOrder" $i
	Color "BackgroundColor3" $cardR $cardG $cardB
	CloseProps
	Aspect 1
	Corner 12
	Stroke $purpleR $purpleG $purpleB 2
	Open "ImageLabel" "PortraitImage"
	Anchor 0.5 0.5
	Pos 0.5 0 0.5 0
	UDim2 1 0 1 0
	Num "BackgroundTransparency" 1
	Tok "ScaleType" 4
	CloseProps
	Corner 12
	CloseItem
	Open "TextLabel" "UnitLevelText"
	Anchor 0.5 1
	Pos 0.5 0 1 -2
	UDim2 0.9 0 0 16
	Color "BackgroundColor3" $darkR $darkG $darkB
	Num "BackgroundTransparency" 0.25
	Str "Text" ""
	Color "TextColor3" $textR $textG $textB
	Tok "TextXAlignment" 2
	Bool "TextScaled" $true
	Font 700
	Int "ZIndex" 2
	Bool "AutoLocalize" $false
	CloseProps
	Corner 6
	TextConstraint 9 12
	CloseItem
	CloseItem
}
CloseItem
CloseItem

# Sprint
Open "Frame" "Shift"
Anchor 1 1
Pos 0.5 -336 1 -16
UDim2 0 96 0 118
Num "BackgroundTransparency" 1
Int "ZIndex" 3
CloseProps
List 1 0 1 4
Open "ImageButton" "ImageButton"
UDim2 0 84 0 84
Int "LayoutOrder" 1
Color "BackgroundColor3" $cardR $cardG $cardB
	Tok "ScaleType" 3
Bool "AutoButtonColor" $true
Bool "Active" $true
CloseProps
Corner 16
Stroke $purpleR $purpleG $purpleB 2
Open "TextLabel" "StateBadge"
Anchor 1 0
Pos 1 4 0 -4
UDim2 0 36 0 18
Color "BackgroundColor3" $purpleR $purpleG $purpleB
Str "Text" "OFF"
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 2
Bool "TextScaled" $true
Font 800
Int "ZIndex" 3
Bool "AutoLocalize" $false
CloseProps
Corner 8
TextConstraint 10 12
CloseItem
CloseItem
Open "TextLabel" "Caption"
UDim2 1 0 0 22
Int "LayoutOrder" 2
Num "BackgroundTransparency" 1
Str "Text" (U "BE60 B974 AC8C 0020 AC77 AE30")
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 2
Bool "TextScaled" $true
Font 600
Bool "AutoLocalize" $false
CloseProps
TextConstraint 11 14
CloseItem
CloseItem

# Aura
Open "Frame" "Aura"
Anchor 0 1
Pos 0.5 336 1 -16
UDim2 0 96 0 118
Num "BackgroundTransparency" 1
Int "ZIndex" 3
CloseProps
List 1 0 1 4
Open "ImageButton" "ImageButton"
UDim2 0 84 0 84
Int "LayoutOrder" 1
Color "BackgroundColor3" $cardR $cardG $cardB
	Tok "ScaleType" 3
Bool "AutoButtonColor" $true
Bool "Active" $true
CloseProps
Corner 16
Stroke $purpleR $purpleG $purpleB 2
Open "TextLabel" "PowerText"
Anchor 0.5 1
Pos 0.5 0 1 -4
UDim2 0.8 0 0 20
Num "BackgroundTransparency" 1
Str "Text" ""
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 2
Bool "TextScaled" $true
Font 800
Int "ZIndex" 2
Bool "AutoLocalize" $false
CloseProps
TextConstraint 12 18
CloseItem
CloseItem
Open "TextLabel" "Caption"
UDim2 1 0 0 22
Int "LayoutOrder" 2
Num "BackgroundTransparency" 1
Str "Text" (U "C624 C624 B77C")
Color "TextColor3" $textR $textG $textB
Tok "TextXAlignment" 2
Bool "TextScaled" $true
Font 600
Bool "AutoLocalize" $false
CloseProps
TextConstraint 11 14
CloseItem
CloseItem

CloseItem
A "</roblox>"
[System.IO.File]::WriteAllText($outPath, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
Write-Output "wrote $($sb.Length) chars"
