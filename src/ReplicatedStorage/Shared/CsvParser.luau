--!strict
--[[
	CsvParser
	역할: CSV 형식 문자열을 파싱하여 행(row) 테이블 배열로 변환합니다.
]]

local CsvParser = {}

local function trim(value: string): string
	return (string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", ""))
end

local function splitCsvLine(line: string): { string }
	local columns: { string } = {}
	local fieldStart = 1

	while fieldStart <= #line do
		local commaIndex = string.find(line, ",", fieldStart, true)
		if commaIndex == nil then
			table.insert(columns, trim(string.sub(line, fieldStart)))
			break
		end

		table.insert(columns, trim(string.sub(line, fieldStart, commaIndex - 1)))
		fieldStart = commaIndex + 1
	end

	if #line > 0 and string.sub(line, -1) == "," then
		table.insert(columns, "")
	end

	return columns
end

function CsvParser.parse(csvContent: string): { { [string]: string } }
	local rows: { { [string]: string } } = {}
	local headers: { string }? = nil

	for line in string.gmatch(csvContent, "[^\r\n]+") do
		local trimmedLine = trim(line)
		if trimmedLine == "" or string.sub(trimmedLine, 1, 1) == "#" then
			continue
		end

		local columns: { string } = splitCsvLine(trimmedLine)

		if #columns == 0 then
			continue
		end

		if headers == nil then
			headers = columns
			continue
		end

		local row: { [string]: string } = {}
		for index, header in headers do
			row[header] = columns[index] or ""
		end

		table.insert(rows, row)
	end

	return rows
end

return CsvParser
