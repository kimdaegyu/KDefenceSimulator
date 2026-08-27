--!strict
--[[
	CsvParser
	역할: CSV 형식 문자열을 파싱하여 행(row) 테이블 배열로 변환합니다.
]]

local CsvParser = {}

local UTF8_BOM = string.char(0xEF, 0xBB, 0xBF)

local function trim(value: string): string
	return (string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", ""))
end

local function unescapeCsvField(field: string): string
	if #field >= 2 and string.sub(field, 1, 1) == '"' and string.sub(field, -1) == '"' then
		local inner = string.sub(field, 2, -2)
		return string.gsub(inner, '""', '"')
	end

	return field
end

local function splitCsvLine(line: string): { string }
	local columns: { string } = {}
	local fieldChars: { string } = {}
	local inQuotes = false
	local index = 1

	local function flushField()
		local field = table.concat(fieldChars)
		table.insert(columns, unescapeCsvField(trim(field)))
		table.clear(fieldChars)
	end

	while index <= #line do
		local char = string.sub(line, index, index)
		if char == '"' then
			if inQuotes and string.sub(line, index + 1, index + 1) == '"' then
				table.insert(fieldChars, '"')
				index += 2
				continue
			end

			inQuotes = not inQuotes
		elseif char == "," and not inQuotes then
			flushField()
		else
			table.insert(fieldChars, char)
		end

		index += 1
	end

	flushField()
	return columns
end

local function stripUtf8Bom(content: string): string
	if string.sub(content, 1, #UTF8_BOM) == UTF8_BOM then
		return string.sub(content, #UTF8_BOM + 1)
	end

	return content
end

function CsvParser.parse(csvContent: string): { { [string]: string } }
	csvContent = stripUtf8Bom(csvContent)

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
		for columnIndex, header in headers do
			row[header] = columns[columnIndex] or ""
		end

		table.insert(rows, row)
	end

	return rows
end

return CsvParser
