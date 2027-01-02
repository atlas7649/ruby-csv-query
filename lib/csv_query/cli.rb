require "optparse"

module CsvQuery
  class CLI
    def self.run(argv)
      options = {
        format: "table", select: nil, where: [], reject: [], sort: nil,
        distinct: false, count: false, limit: nil, offset: nil,
        head: nil, tail: nil, reverse: false,
        sum: nil, avg: nil, min: nil, max: nil,
        delimiter: nil, pretty: false
      }
      parser = OptionParser.new do |o|
        o.banner = "Usage: csvq [options] [FILE]"
        o.on("-s", "--select COLS", "Comma-separated columns to keep") do |v|
          options[:select] = v.split(",").map(&:strip)
        end
        o.on("-w", "--where EXPR", "Filter expression (repeatable)") do |v|
          options[:where] << v
        end
        o.on("--reject EXPR", "Exclude rows matching expression (repeatable)") do |v|
          options[:reject] << v
        end
        o.on("--sort COL", "Sort by column, append :desc") do |v|
          options[:sort] = v
        end
        o.on("-o", "--offset N", Integer, "Skip first N rows") do |v|
          options[:offset] = v
        end
        o.on("-n", "--limit N", Integer, "Limit output rows") do |v|
          options[:limit] = v
        end
        o.on("--head N", Integer, "Print first N rows") do |v|
          options[:head] = v
        end
        o.on("-t", "--tail N", Integer, "Print last N rows") do |v|
          options[:tail] = v
        end
        o.on("-d", "--distinct", "Drop duplicate rows") { options[:distinct] = true }
        o.on("-c", "--count", "Print number of rows") { options[:count] = true }
        o.on("--reverse", "Reverse row order") { options[:reverse] = true }
        o.on("-f", "--format FMT", "table|csv|json|jsonl|markdown|md") do |v|
          options[:format] = v
        end
        o.on("--delimiter SEP", "Field delimiter for input/output (default comma)") do |v|
          options[:delimiter] = v.gsub(/\\t/, "\t").gsub(/\\n/, "\n")
        end
        o.on("--pretty", "Pretty-print JSON output") { options[:pretty] = true }
        o.on("--sum COL", "Print sum of a numeric column") do |v|
          options[:sum] = v
        end
        o.on("--avg COL", "Print average of a numeric column") do |v|
          options[:avg] = v
        end
        o.on("--average COL", "Print average of a numeric column") do |v|
          options[:avg] = v
        end
        o.on("--min COL", "Print minimum value in a column") do |v|
          options[:min] = v
        end
        o.on("--max COL", "Print maximum value in a column") do |v|
          options[:max] = v
        end
        o.on("-v", "--version", "Print version") do
          puts "csvq #{VERSION}"
          exit
        end
        o.on("-h", "--help", "Show help") do
          puts o
          exit
        end
      end
      parser.parse!(argv)

      file = argv[0] || "-"
      read_options = {}
      read_options[:col_sep] = options[:delimiter] unless options[:delimiter].nil?
      table = Table.from_file(file, **read_options)
      options[:where].each { |w| table = table.where(w) }
      options[:reject].each { |r| table = table.reject(r) }
      if options[:sort]
        sort_spec = options[:sort].to_s.strip
        if table.headers.include?(sort_spec)
          col = sort_spec
          dir = nil
        elsif sort_spec =~ /\A(.+):\s*((?:asc|desc)?)\s*\z/i
          col = $1.strip
          dir = $2.strip
        else
          col = sort_spec
          dir = nil
        end
        table = table.sort_by(col, dir.to_s.downcase == "desc" ? :desc : :asc)
      end
      table = table.select(options[:select]) if options[:select]
      table = table.distinct if options[:distinct]
      table = table.offset(options[:offset]) unless options[:offset].nil?
      table = table.limit(options[:limit]) unless options[:limit].nil?
      table = table.head(options[:head]) unless options[:head].nil?
      table = table.reverse if options[:reverse]
      table = table.tail(options[:tail]) unless options[:tail].nil?

      if options[:sum]
        puts table.sum(options[:sum])
      elsif options[:avg]
        puts table.average(options[:avg])
      elsif options[:min]
        puts table.minimum(options[:min])
      elsif options[:max]
        puts table.maximum(options[:max])
      elsif options[:count]
        puts table.count
      else
        format_options = {}
        format_options[:col_sep] = options[:delimiter] unless options[:delimiter].nil?
        format_options[:pretty] = true if options[:pretty]
        output = Formatters.format(table, options[:format], **format_options)
        print output
        puts unless output.end_with?("\n")
      end
    rescue => e
      warn "csvq: #{e.message}"
      exit 1
    end
  end
end
