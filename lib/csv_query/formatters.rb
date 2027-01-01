module CsvQuery
  module Formatters
    def self.format(table, format, **options)
      case format.to_s.downcase
      when "csv" then csv(table, **options)
      when "json" then json(table, **options)
      when "jsonl", "ndjson", "jsonlines" then jsonl(table, **options)
      when "markdown", "md" then markdown(table, **options)
      else table_format(table)
      end
    end

    def self.csv(table, **options)
      col_sep = options[:col_sep] || ","
      return "" if table.headers.empty?
      CSV.generate(col_sep: col_sep) do |csv|
        csv << table.headers
        table.rows.each { |r| csv << table.headers.map { |h| r[h] } }
      end
    end

    def self.json(table, **options)
      rows = table.rows.map { |r| table.headers.each_with_object({}) { |h, o| o[h] = r[h] } }
      if options[:pretty] || options["pretty"]
        JSON.pretty_generate(rows)
      else
        rows.to_json
      end
    end

    def self.jsonl(table, **options)
      table.rows.map { |r| table.headers.each_with_object({}) { |h, o| o[h] = r[h] } }.map(&:to_json).join("\n")
    end

    def self.markdown(table, **options)
      return "" if table.headers.empty?
      header = "| " + table.headers.map { |h| h.to_s.gsub("|", "\\|") }.join(" | ") + " |"
      separator = "| " + table.headers.map { |_| "---" }.join(" | ") + " |"
      body = table.rows.map do |r|
        "| " + table.headers.map { |h| r[h].to_s.gsub("|", "\\|") }.join(" | ") + " |"
      end
      ([header, separator] + body).join("\n")
    end

    def self.table_format(table)
      return "" if table.headers.empty?
      widths = table.headers.map.with_index do |h, i|
        vals = table.rows.map { |r| r[h].to_s.length }
        [h.to_s.length, *vals].max
      end
      header_line = table.headers.map.with_index { |h, i| h.to_s.ljust(widths[i]) }.join("  ")
      separator = widths.map { |w| "-" * w }.join("  ")
      body = table.rows.map do |r|
        table.headers.map.with_index { |h, i| r[h].to_s.ljust(widths[i]) }.join("  ")
      end
      ([header_line, separator] + body).join("\n")
    end
  end
end
