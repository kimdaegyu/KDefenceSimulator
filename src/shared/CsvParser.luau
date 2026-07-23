--!strict
--[[
	CsvParser
	역할: CSV 형식 문자열을 파싱하여 행(row) 테이블 배열로 변환합니다.
	      DataLoader 및 데이터 .txt/.csv 파일 로딩에 사용됩니다.
]]

local CsvParser = {}

local function trim(value: string): string
	return (string.gsub(value, "^[%s]+", ""):gsub("[%s]+$", ""))
end

function CsvParser.parse(csvContent: string): { { [string]: string } }
	local rows: { { [string]: string } } = {}
	local headers: { string }? = nil

	for line in string.gmatch(csvContent, "[^\r\n]+") do
		local trimmedLine = trim(line)
		if trimmedLine == "" or string.sub(trimmedLine, 1, 1) == "#" then
			continue
		end

		local columns: { string } = {}
		for column in string.gmatch(trimmedLine, "([^,]+)") do
			table.insert(columns, trim(column))
		end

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
