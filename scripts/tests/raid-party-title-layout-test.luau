-- Prepend RaidPartyTitleLayout.luau with its final return removed.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

local Layout = RaidPartyTitleLayout

local function screen(design: number, scale: number): number
	return design * scale
end

-- PC: 제목은 버튼 행과 분리되고, 입력 폭은 640을 넘지 않습니다.
local pc = Layout.createChrome(true, 1, 1460, false, 660, 52, 12, 0, 360, 8, 6)
check(pc.ShowTitle and pc.TitleWidth == 640, "pc title width is capped")
check(pc.InputSize == 22 and pc.LabelSize == 20, "pc title text keeps the design size")
check(pc.ButtonHeight == 52 and pc.VisibilityHeight == 48, "pc buttons stay on their own row height")
check(pc.FooterHeight == 48 + 10 + pc.LabelHeight + 4 + pc.FieldHeight + 10 + 52, "create footer stacks visibility, title, buttons")
check(pc.CreateHeight + pc.FooterHeight + 52 + 12 == 660, "create body and footer stay inside the panel")
check(pc.SlotSize == 360, "pc stage cards keep their size")
check(pc.SlotSize + 16 + 6 <= pc.CardsHeight, "stage cards fit above the title")

-- 모바일: 전체 배율을 더 낮추지 않고, 글자와 터치만 키웁니다.
local phone = Layout.createChrome(true, 0.55, 1500, true, 660, 52, 12, 0, 360, 8, 6)
check(phone.TitleWidth == 1460, "phone title uses the available width")
check(screen(phone.InputSize, 0.55) >= 16, "phone input stays readable")
check(screen(phone.LabelSize, 0.55) >= 15, "phone label stays readable")
check(screen(phone.ButtonHeight, 0.55) >= 44, "phone create button keeps a 44px touch size")
check(phone.SlotSize < 360 and phone.SlotSize + 16 + 6 <= phone.CardsHeight, "phone stage cards shrink instead of the whole gui")
check(phone.CreateHeight + phone.FooterHeight + 52 + 12 == 660, "phone layout still fits the design panel")

-- 목적지 변경은 제목 칸을 넣지 않습니다.
local change = Layout.createChrome(false, 1, 1460, false, 660, 52, 12, 44, 360, 8, 6)
check(change.FooterHeight == 52 and change.CardsHeight == change.CreateHeight - 44, "change mode keeps the notice and the buttons only")

-- 대기실: 짧은 제목은 연필과 한 덩어리로 가운데에 두고, 파티원은 연필 자리를 비우지 않습니다.
local leader = Layout.roomChrome(860, 1, true, 220, 32)
check(leader.ShowEdit and leader.Hit == 44 and leader.Gap == 10, "leader pencil has a gap and a 44px target")
check(leader.ClusterWidth == leader.TextWidth + 10 + 44, "leader cluster is title plus pencil")
check(leader.ClusterWidth < 860 and leader.TextWidth == 220, "short title stays beside the pencil")

local member = Layout.roomChrome(860, 1, false, 220, 32)
check(not member.ShowEdit and member.Hit == 0 and member.Gap == 0, "member layout has no pencil gap")
check(member.ClusterWidth == member.TextWidth, "member title is centered alone")

-- 긴 제목은 잘리지 않고 행이 커지며, 연필은 화면 안에 남습니다.
local longTitle = Layout.roomChrome(420, 1, true, 5000, 96)
check(longTitle.TextWidth + longTitle.Gap + longTitle.Hit <= 420, "long title keeps the pencil inside")
check(longTitle.TextHeight >= 96 and longTitle.RowHeight >= 96, "a title past two lines grows the row")
check(longTitle.BodyOffset == longTitle.RowHeight + 12, "the body moves down with the title row")

-- 모바일에서 측정이 첫 단어에서 끊겨도 한국어 제목은 한 줄로 남습니다.
check(Layout.estimateUnwrappedWidth("함께 레이드해요!", 32) > 32 * 7, "korean title estimate covers every syllable")
check(Layout.resolvedTitleWidth(64, 260) == 260, "a first-word measurement expands to the full title")
check(Layout.resolvedTitleWidth(220, 260) == 220, "a full measurement keeps its own width")
local mobileTitle = Layout.roomChrome(900, 0.55, true, Layout.resolvedTitleWidth(64, 260), 36)
check(mobileTitle.Wrapped == false and mobileTitle.TextWidth == 260, "a short korean title stays on one line")
check(mobileTitle.TextWidth + mobileTitle.Gap + mobileTitle.Hit <= 900, "the one-line title keeps the pencil beside it")

local phoneRoom = Layout.roomChrome(1460, 0.55, true, 480, 40)
check(screen(phoneRoom.FontSize, 0.55) >= 18, "phone room title stays readable")
check(screen(phoneRoom.Hit, 0.55) >= 44, "phone pencil target stays at least 44px after scale")
check(phoneRoom.ClusterWidth <= 1460, "phone room cluster fits the row")

-- 키보드: 입력란은 남기고, 이미 위에 있으면 패널을 밀지 않습니다.
check(Layout.keyboardLift(340, 250, 360, 50) == 189, "keyboard lifts the footer above the lower half")
check(Layout.keyboardLift(120, 40, 360, 50) == 0, "a field already above the keyboard stays put")
local clamped = Layout.keyboardLift(400, 30, 360, 48)
check(clamped == 22 and 30 - clamped >= 8, "the title field stays on screen when the footer is tall")
check(Layout.keyboardLift(100, 10, 0, 40) == 0, "missing host height does not move the panel")

print(`raid party title layout: {passed} passed, {failures} failed`)
if failures > 0 then
	error("raid party title layout test failed")
end
