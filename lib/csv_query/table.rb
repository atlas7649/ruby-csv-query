require "csv"

module CsvQuery
  class Table
    include Enumerable

    attr_reader :headers, :rows

    def initialize(headers = [], rows = [])
      @headers = Array(headers).map(&:to_s)
      @rows = Array(rows).map { |row| normalize_row(row) }
    end

    def self.from_csv(text, **options)
      col_sep = options[:col_sep] || options["col_sep"] || ","
      csv_options = { col_sep: col_sep }
      csv_options[:quote_char] = options[:quote_char] || options["quote_char"] if options.key?(:quote_char) || options.key?("quote_char")

      source = text.nil? ? "" : text.to_s
      source = source.sub(/\A\uFEFF/, "")
      parsed = CSV.parse(source, headers: true, **csv_options)
      headers = Array(parsed.headers).map(&:to_s)
      rows = parsed.map do |record|
        headers.each_with_object({}) { |header, row| row[header] = record[header] }
      end
      new(headers, rows)
    rescue CSV::MalformedCSVError => e
      raise ArgumentError, e.message
    end

    def self.from_file(source, **options)
      content =
        if source == "-" || source.to_s == "-"
          STDIN.read
        elsif source.respond_to?(:read)
          source.read
        else
          File.read(source.to_s)
        end
      from_csv(content, **options)
    end

    def each(&block)
      @rows.each(&block)
    end

    def size
      @rows.size
    end

    def length
      @rows.size
    end

    def empty?
      @rows.empty?
    end

    def to_a
      @rows.map(&:dup)
    end

    def ==(other)
      return false unless other.is_a?(Table)
      headers == other.headers && rows == other.rows
    end

    alias eql? ==

    def hash
      [self.class, headers, rows].hash
    end

    def select(*args, &block)
      if block_given? && args.empty?
        return self.class.new(@headers, @rows.select { |row| yield(row) })
      end

      columns = args.flatten
      if columns.empty?
        return self.class.new(@headers, @rows.map(&:dup))
      end

      if columns.length == 1 && columns.first.is_a?(String) && columns.first.include?(",")
        columns = columns.first.split(",")
      end

      cols = columns.map(&:to_s).map(&:strip).reject(&:empty?)
      return self.class.new(@headers, @rows.map(&:dup)) if cols.empty?

      unknown = cols.find { |col| !@headers.include?(col) }
      raise ArgumentError, "unknown column: #{unknown}" if unknown

      new_rows = @rows.map do |row|
        cols.each_with_object({}) { |col, out| out[col] = row[col] }
      end
      self.class.new(cols, new_rows)
    end

    def where(expr = nil, &block)
      if block_given? && expr.nil?
        return self.class.new(@headers, @rows.select { |row| yield(row) })
      end

      if expr.is_a?(Proc)
        filtered = @rows.select { |row| expr.call(row) }
        filtered = filtered.select { |row| yield(row) } if block_given?
        return self.class.new(@headers, filtered)
      end

      predicate = CsvQuery::Condition.parse(expr, @headers)
      filtered = @rows.select { |row| predicate.call(row) }
      filtered = filtered.select { |row| yield(row) } if block_given?
      self.class.new(@headers, filtered)
    end

    alias filter where

    def reject(expr = nil, &block)
      if block_given? && expr.nil?
        return self.class.new(@headers, @rows.reject { |row| yield(row) })
      end

      if expr.is_a?(Proc)
        rejected = @rows.reject { |row| expr.call(row) }
        rejected = rejected.reject { |row| yield(row) } if block_given?
        return self.class.new(@headers, rejected)
      end

      predicate = CsvQuery::Condition.parse(expr, @headers)
      rejected = @rows.reject { |row| predicate.call(row) }
      rejected = rejected.reject { |row| yield(row) } if block_given?
      self.class.new(@headers, rejected)
    end

    def find(*args, &block)
      expr = args.first

      if args.empty? && !block_given?
        return @rows.first
      end

      if expr.nil? && block_given?
        return @rows.find { |row| yield(row) }
      end

      if expr.is_a?(Proc)
        return @rows.find { |row| expr.call(row) && (!block_given? || yield(row)) }
      end

      predicate = CsvQuery::Condition.parse(expr, @headers)
      @rows.find { |row| predicate.call(row) && (!block_given? || yield(row)) }
    end

    def sort_by(first = nil, second = nil, &block)
      direction = :asc
      column = nil
      key_proc = block

      if block_given?
        if first.is_a?(Symbol) && %i[asc desc].include?(first)
          direction = first
          if second.is_a?(String) || second.is_a?(Symbol) || second.is_a?(Integer)
            column = second
          end
        elsif first.is_a?(String) || first.is_a?(Symbol) || first.is_a?(Integer)
          column = first
          direction = normalize_direction(second) if second
        end
      else
        if first.is_a?(Symbol) && %i[asc desc].include?(first)
          direction = first
          if second.is_a?(String) || second.is_a?(Symbol) || second.is_a?(Integer)
            column = second
          end
        elsif first.is_a?(String) || first.is_a?(Symbol) || first.is_a?(Integer)
          column = first
          direction = normalize_direction(second) if second
        end
        key_proc = nil
      end

      if !block_given? && column && !@headers.include?(column.to_s)
        raise ArgumentError, "unknown column: #{column}"
      end

      value_proc =
        if key_proc
          key_proc
        elsif column
          ->(row) { row[column.to_s] }
        else
          ->(row) { row }
        end

      reverse = direction == :desc
      indexed = @rows.each_with_index.map { |row, index| [row, index] }
      sorted = indexed.sort do |(left_row, left_index), (right_row, right_index)|
        comparison = compare_values(value_proc.call(left_row), value_proc.call(right_row)) || 0
        comparison = -comparison if reverse
        comparison.zero? ? (left_index <=> right_index) : comparison
      end.map(&:first)

      self.class.new(@headers, sorted)
    end

    def distinct
      self.class.new(@headers, @rows.uniq)
    end

    def limit(count)
      return self if count.nil?
      n = count.to_i
      return self.class.new(@headers, []) if n < 0
      self.class.new(@headers, @rows.first(n))
    end

    def offset(count)
      return self if count.nil?
      n = count.to_i
      return self if n < 0
      self.class.new(@headers, @rows.drop(n))
    end

    def head(count = nil)
      return self if count.nil?
      n = count.to_i
      return self.class.new(@headers, []) if n < 0
      limit(n)
    end

    def tail(count = nil)
      return self if count.nil?
      n = count.to_i
      return self.class.new(@headers, []) if n < 0
      return self if n >= @rows.size
      self.class.new(@headers, @rows.last(n))
    end

    def slice(offset, length = nil)
      selected =
        if offset.is_a?(Range)
          @rows[offset]
        elsif length.nil?
          @rows[offset..]
        else
          @rows[offset, length]
        end
      self.class.new(@headers, Array(selected))
    end

    def first(count = nil)
      return @rows.first if count.nil?
      n = count.to_i
      return self.class.new(@headers, []) if n < 0
      self.class.new(@headers, @rows.first(n))
    end

    def last(count = nil)
      return @rows.last if count.nil?
      n = count.to_i
      return self.class.new(@headers, []) if n < 0
      self.class.new(@headers, @rows.last(n))
    end

    def reverse
      self.class.new(@headers, @rows.reverse)
    end

    def pluck(column)
      col = column.to_s
      raise ArgumentError, "unknown column: #{col}" unless @headers.include?(col)
      @rows.map { |row| row[col] }
    end

    def group_by(column = nil, &block)
      if column.nil? && block_given?
        return super(&block)
      end

      col = column.to_s
      raise ArgumentError, "unknown column: #{col}" unless @headers.include?(col)

      groups = {}
      @rows.each do |row|
        key = row[col]
        groups[key] ||= []
        groups[key] << row
      end
      groups.transform_values { |rows| self.class.new(@headers, rows) }
    end

    def sum(column = nil, &block)
      ensure_column!(column) unless column.nil?
      values = aggregate_values(column, &block)
      numbers = values.filter_map do |value|
        next if value.nil?
        to_number(value)
      end
      numbers.sum(0)
    end

    def average(column = nil, &block)
      ensure_column!(column) unless column.nil?
      values = aggregate_values(column, &block)
      numbers = values.filter_map do |value|
        next if value.nil?
        to_number(value)
      end
      return nil if numbers.empty?
      numbers.sum(0) / numbers.size.to_f
    end

    alias avg average

    def minimum(column = nil, &block)
      ensure_column!(column) unless column.nil?
      values = aggregate_values(column, &block).reject(&:nil?)
      return nil if values.empty?
      values.min { |a, b| compare_values(a, b) }
    end

    alias min minimum

    def maximum(column = nil, &block)
      ensure_column!(column) unless column.nil?
      values = aggregate_values(column, &block).reject(&:nil?)
      return nil if values.empty?
      values.max { |a, b| compare_values(a, b) }
    end

    alias max maximum

    def count(column = nil, &block)
      if column.nil?
        return block_given? ? @rows.count { |row| yield(row) } : @rows.size
      end

      col = column.to_s
      raise ArgumentError, "unknown column: #{col}" unless @headers.include?(col)

      if block_given?
        @rows.count { |row| value = row[col]; !value.nil? && yield(value) }
      else
        @rows.count { |row| !row[col].nil? }
      end
    end

    def join(other, type: :inner, on: nil, left_on: nil, right_on: nil, **options)
      on = on || options[:on] || options["on"]
      left_on = left_on || options[:left_on] || options["left_on"]
      right_on = right_on || options[:right_on] || options["right_on"]
      type = (type || options[:type] || options["type"] || :inner).to_sym

      unless %i[inner left right full].include?(type)
        raise ArgumentError, "unknown join type: #{type}"
      end

      right_table = coerce_join_target(other)

      left_key = left_on&.to_s
      right_key = right_on&.to_s
      on_key = on&.to_s

      if on_key
        left_key = right_key = on_key
      end

      if left_key.nil? && right_key.nil?
        common = @headers.find { |header| right_table.headers.include?(header) }
        raise ArgumentError, "no common column for join" unless common
        left_key = right_key = common
      elsif left_key.nil?
        left_key = right_table.headers.include?(right_key) ? right_key : (@headers.find { |header| right_table.headers.include?(header) } || right_key)
      elsif right_key.nil?
        right_key = @headers.include?(left_key) ? left_key : (right_table.headers.find { |header| @headers.include?(header) } || left_key)
      end

      raise ArgumentError, "unknown join key: #{left_key}" unless @headers.include?(left_key)
      if right_table.headers.any? && !right_table.headers.include?(right_key)
        raise ArgumentError, "unknown join key: #{right_key}"
      end

      result_headers = @headers.dup
      right_name_for = {}
      right_table.headers.each do |header|
        next if header == right_key
        name = header
        if result_headers.include?(name)
          name = "#{header}_right"
          suffix = 2
          while result_headers.include?(name)
            name = "#{header}_right#{suffix}"
            suffix += 1
          end
        end
        right_name_for[header] = name
        result_headers << name
      end

      right_index = Hash.new { |hash, key| hash[key] = [] }
      right_table.rows.each_with_index do |row, index|
        right_index[row[right_key]] << [row, index]
      end

      make_row = lambda do |left_row, right_row|
        row = {}
        @headers.each { |header| row[header] = left_row ? left_row[header] : nil }
        right_table.headers.each do |header|
          next if header == right_key
          row[right_name_for[header]] = right_row ? right_row[header] : nil
        end
        if left_row.nil? && left_key == right_key && right_row
          row[left_key] = right_row[right_key]
        end
        row
      end

      result_rows = []

      case type
      when :inner
        @rows.each do |left_row|
          (right_index[left_row[left_key]] || []).each do |right_row, _index|
            result_rows << make_row.call(left_row, right_row)
          end
        end
      when :left
        @rows.each do |left_row|
          matches = right_index[left_row[left_key]] || []
          if matches.empty?
            result_rows << make_row.call(left_row, nil)
          else
            matches.each { |right_row, _index| result_rows << make_row.call(left_row, right_row) }
          end
        end
      when :right
        right_table.rows.each do |right_row|
          matches = @rows.select { |left_row| left_row[left_key] == right_row[right_key] }
          if matches.empty?
            result_rows << make_row.call(nil, right_row)
          else
            matches.each { |left_row| result_rows << make_row.call(left_row, right_row) }
          end
        end
      when :full
        @rows.each do |left_row|
          matches = right_index[left_row[left_key]] || []
          if matches.empty?
            result_rows << make_row.call(left_row, nil)
          else
            matches.each { |right_row, _index| result_rows << make_row.call(left_row, right_row) }
          end
        end
        right_table.rows.each do |right_row|
          next if @rows.any? { |left_row| left_row[left_key] == right_row[right_key] }
          result_rows << make_row.call(nil, right_row)
        end
      end

      self.class.new(result_headers, result_rows)
    end

    def left_join(other, **options)
      opts = options.dup
      opts[:type] = :left
      join(other, **opts)
    end

    def right_join(other, **options)
      opts = options.dup
      opts[:type] = :right
      join(other, **opts)
    end

    def full_join(other, **options)
      opts = options.dup
      opts[:type] = :full
      join(other, **opts)
    end

    private

    def normalize_row(row)
      return {} if row.nil?

      if row.is_a?(Hash)
        @headers.each_with_object({}) do |header, out|
          if row.key?(header)
            out[header] = row[header]
          elsif row.key?(header.to_sym)
            out[header] = row[header.to_sym]
          else
            out[header] = nil
          end
        end
      elsif row.is_a?(Array)
        @headers.each_with_index.with_object({}) do |(header, index), out|
          out[header] = row[index]
        end
      else
        @headers.each_with_object({}) do |header, out|
          out[header] = row.respond_to?(:[]) ? row[header] : nil
        end
      end
    end

    def coerce_join_target(other)
      case other
      when Table
        other
      when Hash
        Table.new(other.keys.map(&:to_s), [other])
      when Array
        headers = other.flat_map do |row|
          if row.is_a?(Hash)
            row.keys.map(&:to_s)
          elsif row.respond_to?(:keys)
            row.keys.map(&:to_s)
          elsif row.respond_to?(:to_h)
            row.to_h.keys.map(&:to_s)
          else
            []
          end
        end.uniq
        Table.new(headers, other)
      when nil
        Table.new([], [])
      else
        raise ArgumentError, "unsupported join target: #{other.class}"
      end
    end

    def ensure_column!(column)
      return if column.nil?
      col = column.to_s
      raise ArgumentError, "unknown column: #{col}" unless @headers.include?(col)
    end

    def aggregate_values(column, &block)
      if column.nil?
        if block_given?
          @rows.map { |row| yield(row) }
        else
          @rows.map { |row| row }
        end
      else
        col = column.to_s
        @rows.map do |row|
          value = row[col]
          block_given? ? yield(value) : value
        end
      end
    end

    def to_number(value)
      return nil unless CsvQuery::Condition.numeric?(value)
      if CsvQuery::Condition.integer_string?(value)
        Integer(value.to_s.strip, 10)
      else
        Float(value)
      end
    end

    def compare_values(left, right)
      return 0 if left.nil? && right.nil?
      return -1 if left.nil?
      return 1 if right.nil?

      left_number = to_number(left)
      right_number = to_number(right)
      if left_number && right_number
        left_number <=> right_number
      else
        (left.to_s <=> right.to_s) || 0
      end
    end

    def normalize_direction(value)
      value.to_s.downcase == "desc" ? :desc : :asc
    end

    public

    def take(count)
      limit(count)
    end

    def skip(count)
      offset(count)
    end

    def drop(count)
      offset(count)
    end
  end
end
