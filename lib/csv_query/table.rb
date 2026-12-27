module CsvQuery
  class Table
    include Enumerable

    attr_reader :headers, :rows

    def initialize(headers = [], rows = [])
      headers = [] if headers.nil?
      rows = [] if rows.nil?

      if (headers.nil? || headers.empty?) && rows.any? && rows.first.is_a?(Hash)
        headers = rows.first.keys.map(&:to_s)
      end

      @headers = headers.map(&:to_s)
      @rows = rows.map { |row| normalize_row(row, @headers) }
    end

    def self.from_csv(text, **options)
      text = text.nil? ? "" : text.to_s
      text = text.sub(/\A\uFEFF/, "")

      col_sep = options[:col_sep] || options[:delimiter] || options["col_sep"] || options["delimiter"]
      csv_options = { headers: true }
      csv_options[:col_sep] = col_sep unless col_sep.nil?

      parsed = CSV.parse(text, **csv_options)
      headers = []
      rows = []

      if parsed.respond_to?(:headers)
        headers = parsed.headers || []
        rows = parsed.map do |record|
          headers.each_with_object({}) { |header, object| object[header.to_s] = record[header] }
        end
      end

      new(headers, rows)
    end

    def self.from_file(file, **options)
      text =
        if file.respond_to?(:read)
          file.read
        else
          path = file.to_s
          if path == "-"
            STDIN.read
          else
            File.read(path)
          end
        end
      from_csv(text, **options)
    end

    def each(&block)
      @rows.each(&block)
    end

    def select(*columns, &block)
      cols = columns.flatten
      if block && cols.empty?
        self.class.new(@headers.dup, @rows.select { |row| block.call(row) })
      elsif cols.empty?
        self
      else
        selected = cols.map(&:to_s)
        unknown = selected.find { |column| !@headers.include?(column) }
        raise ArgumentError, "unknown column: #{unknown}" if unknown

        new_rows = @rows.map do |row|
          selected.each_with_object({}) { |column, object| object[column] = row[column] }
        end
        self.class.new(selected, new_rows)
      end
    end

    def where(expression = nil, &block)
      if expression.nil? && block.nil?
        self
      elsif expression.respond_to?(:call) && block.nil?
        self.class.new(@headers.dup, @rows.select { |row| expression.call(row) })
      elsif block && expression.nil?
        self.class.new(@headers.dup, @rows.select { |row| block.call(row) })
      else
        predicate = Condition.parse(expression, @headers)
        self.class.new(@headers.dup, @rows.select { |row| predicate.call(row) })
      end
    end

    alias filter where

    def reject(expression = nil, &block)
      if expression.nil? && block.nil?
        self
      elsif expression.respond_to?(:call) && block.nil?
        self.class.new(@headers.dup, @rows.reject { |row| expression.call(row) })
      elsif block && expression.nil?
        self.class.new(@headers.dup, @rows.reject { |row| block.call(row) })
      else
        predicate = Condition.parse(expression, @headers)
        self.class.new(@headers.dup, @rows.reject { |row| predicate.call(row) })
      end
    end

    def find(expression = nil, &block)
      if expression.nil? && block.nil?
        @rows.first
      elsif expression.respond_to?(:call) && block.nil?
        @rows.find { |row| expression.call(row) }
      elsif block && expression.nil?
        @rows.find { |row| block.call(row) }
      else
        predicate = Condition.parse(expression, @headers)
        @rows.find { |row| predicate.call(row) }
      end
    end

    def sort_by(*arguments, &block)
      direction = :asc
      column = nil

      if arguments.size >= 1
        first = arguments[0]
        if first.is_a?(Symbol) && %i[asc desc].include?(first)
          direction = first
          column = arguments[1] unless arguments.size < 2
        else
          column = first
          direction = arguments[1] unless arguments.size < 2
        end
      end

      direction = direction.to_s.downcase == "desc" ? :desc : :asc

      if column && !(column.is_a?(Symbol) && %i[asc desc].include?(column))
        column_name = column.to_s
        raise ArgumentError, "unknown column: #{column_name}" unless @headers.include?(column_name)
      end

      key_proc =
        if block
          ->(row) { block.call(row) }
        elsif column.nil? || (column.is_a?(Symbol) && %i[asc desc].include?(column))
          ->(_row) { nil }
        else
          ->(row) { row[column.to_s] }
        end

      sorted_rows = stable_sort(@rows, direction, &key_proc)
      self.class.new(@headers.dup, sorted_rows)
    end

    alias sort sort_by

    def distinct
      self.class.new(@headers.dup, @rows.uniq)
    end

    def limit(count)
      return self if count.nil?
      count = count.to_i
      return self.class.new(@headers.dup, []) if count < 0
      self.class.new(@headers.dup, @rows.first(count))
    end

    def offset(count)
      return self if count.nil?
      count = count.to_i
      return self if count < 0
      self.class.new(@headers.dup, @rows.drop(count))
    end

    def reverse
      self.class.new(@headers.dup, @rows.reverse)
    end

    def head(count = nil)
      return self if count.nil?
      count = count.to_i
      return self.class.new(@headers.dup, []) if count < 0
      self.class.new(@headers.dup, @rows.first(count))
    end

    def tail(count = nil)
      return self if count.nil?
      count = count.to_i
      return self.class.new(@headers.dup, []) if count < 0
      self.class.new(@headers.dup, @rows.last(count))
    end

    def slice(*arguments)
      if arguments.size == 1 && arguments[0].is_a?(Range)
        range = arguments[0]
        start = range.begin
        finish = range.end
        start = 0 if start.nil?
        start += @rows.size if start < 0

        if finish.nil?
          selected = start >= @rows.size || start < 0 ? [] : @rows[start..]
        else
          finish += @rows.size if finish < 0
          selected =
            if start < 0 || start >= @rows.size
              []
            elsif range.exclude_end?
              @rows[start...finish]
            else
              @rows[start..finish]
            end
        end
        self.class.new(@headers.dup, selected || [])
      elsif arguments.size == 1
        offset = arguments[0].to_i
        start = offset < 0 ? @rows.size + offset : offset
        if start < 0 || start >= @rows.size
          self.class.new(@headers.dup, [])
        else
          self.class.new(@headers.dup, @rows[start..])
        end
      else
        offset = arguments[0].nil? ? 0 : arguments[0].to_i
        length = arguments[1].nil? ? 0 : arguments[1].to_i
        return self.class.new(@headers.dup, []) if length < 0
        selected = @rows.slice(offset, length)
        self.class.new(@headers.dup, selected || [])
      end
    end

    def first(count = nil)
      return @rows.first if count.nil?
      count = count.to_i
      return self.class.new(@headers.dup, []) if count < 0
      self.class.new(@headers.dup, @rows.first(count))
    end

    def last(count = nil)
      return @rows.last if count.nil?
      count = count.to_i
      return self.class.new(@headers.dup, []) if count < 0
      self.class.new(@headers.dup, @rows.last(count))
    end

    alias take limit
    alias skip offset
    alias drop offset

    def count(column = nil, &block)
      if column.nil?
        if block
          @rows.count { |row| block.call(row) }
        else
          @rows.size
        end
      else
        column_name = column.to_s
        raise ArgumentError, "unknown column: #{column_name}" unless @headers.include?(column_name)
        values = @rows.map { |row| row[column_name] }
        values = values.map { |value| block.call(value) } if block
        values.count { |value| !value.nil? }
      end
    end

    alias size count
    alias length count

    def empty?
      @rows.empty?
    end

    def to_a
      @rows.map(&:dup)
    end

    def pluck(column)
      column_name = column.to_s
      raise ArgumentError, "unknown column: #{column_name}" unless @headers.include?(column_name)
      @rows.map { |row| row[column_name] }
    end

    def group_by(column = nil, &block)
      key_proc =
        if column.nil?
          block || ->(row) { row }
        else
          column_name = column.to_s
          raise ArgumentError, "unknown column: #{column_name}" unless @headers.include?(column_name)
          ->(row) { row[column_name] }
        end

      groups = {}
      @rows.each do |row|
        key = key_proc.call(row)
        groups[key] ||= self.class.new(@headers.dup, [])
        groups[key].rows << row.dup
      end
      groups
    end

    def sum(column = nil, &block)
      values = aggregation_values(column, &block)
      numbers = values.select { |value| Condition.numeric?(value) }.map { |value| to_number(value) }
      numbers.sum
    end

    def average(column = nil, &block)
      values = aggregation_values(column, &block)
      numbers = values.select { |value| Condition.numeric?(value) }.map { |value| to_number(value) }
      return nil if numbers.empty?
      numbers.sum.to_f / numbers.size
    end

    alias avg average

    def minimum(column = nil, &block)
      values = aggregation_values(column, &block).reject(&:nil?)
      return nil if values.empty?
      values.reduce do |best, value|
        compare_sort_values(value, best, :asc) < 0 ? value : best
      end
    end

    alias min minimum

    def maximum(column = nil, &block)
      values = aggregation_values(column, &block).reject(&:nil?)
      return nil if values.empty?
      values.reduce do |best, value|
        compare_sort_values(value, best, :asc) > 0 ? value : best
      end
    end

    alias max maximum

    def join(other, **options)
      type = (options[:type] || options["type"] || :inner).to_sym
      allowed_types = %i[inner left right full]
      raise ArgumentError, "unknown join type: #{type}" unless allowed_types.include?(type)

      left_key = options[:left_on] || options["left_on"] || options[:on] || options["on"]
      right_key = options[:right_on] || options["right_on"] || options[:on] || options["on"]

      right_table = convert_join_target(other)

      if right_table.nil?
        if left_key.nil? && right_key.nil?
          raise ArgumentError, "no common column"
        end

        key_name = (left_key || right_key).to_s
        raise ArgumentError, "unknown column: #{key_name}" if left_key && !@headers.include?(key_name)

        result_rows =
          case type
          when :inner, :right then []
          when :left, :full then @rows.map { |row| @headers.each_with_object({}) { |header, object| object[header] = row[header] } }
          end
        return self.class.new(@headers.dup, result_rows)
      end

      if left_key.nil? && right_key.nil?
        common_columns = @headers & right_table.headers
        raise ArgumentError, "no common column" if common_columns.empty?
        left_key = right_key = common_columns.first
      end

      left_key = (left_key || right_key).to_s
      right_key = (right_key || left_key).to_s

      raise ArgumentError, "unknown column: #{left_key}" unless @headers.include?(left_key)
      raise ArgumentError, "unknown column: #{right_key}" unless right_table.headers.include?(right_key)

      used_headers = @headers.dup
      column_mapping = []
      right_table.headers.each do |header|
        next if header == right_key
        if @headers.include?(header)
          candidate = "#{header}_right"
          candidate = "#{candidate}_right" while used_headers.include?(candidate)
          used_headers << candidate
          column_mapping << [header, candidate]
        else
          used_headers << header
          column_mapping << [header, header]
        end
      end

      result_headers = @headers.dup + column_mapping.map(&:last)
      right_rows = right_table.rows
      right_matched = Array.new(right_rows.size, false)
      result_rows = []

      @rows.each do |left_row|
        matches = []
        right_rows.each_with_index do |right_row, index|
          matches << [right_row, index] if !left_row[left_key].nil? && !right_row[right_key].nil? && right_row[right_key] == left_row[left_key]
        end

        if matches.empty?
          if type == :left || type == :full
            row = {}
            @headers.each { |header| row[header] = left_row[header] }
            column_mapping.each { |_source, target| row[target] = nil }
            result_rows << row
          end
        else
          matches.each do |right_row, index|
            right_matched[index] = true
            row = {}
            @headers.each { |header| row[header] = left_row[header] }
            column_mapping.each { |source, target| row[target] = right_row[source] }
            result_rows << row
          end
        end
      end

      if type == :right || type == :full
        right_rows.each_with_index do |right_row, index|
          next if right_matched[index]
          row = {}
          @headers.each { |header| row[header] = nil }
          column_mapping.each { |source, target| row[target] = right_row[source] }
          row[left_key] = right_row[right_key] if left_key == right_key
          result_rows << row
        end
      end

      self.class.new(result_headers, result_rows)
    end

    def left_join(other, **options)
      join(other, **options, type: :left)
    end

    def right_join(other, **options)
      join(other, **options, type: :right)
    end

    def full_join(other, **options)
      join(other, **options, type: :full)
    end

    private

    def normalize_row(row, headers)
      if row.is_a?(Array)
        return headers.zip(row).each_with_object({}) do |(header, value), object|
          object[header.to_s] = value
        end
      end

      source = row.is_a?(Hash) ? row : {}
      headers.each_with_object({}) do |header, object|
        value = source[header]
        value = source[header.to_sym] if value.nil? && source.key?(header.to_sym)
        object[header] = value
      end
    end

    def convert_join_target(other)
      return nil if other.nil?
      return other if other.is_a?(Table)

      unless other.is_a?(Array)
        raise ArgumentError, "unsupported join target: #{other.class}"
      end
      return nil if other.empty?

      headers = other.flat_map do |row|
        raise ArgumentError, "join target rows must be hashes" unless row.is_a?(Hash)
        row.keys.map(&:to_s)
      end.uniq

      rows = other.map do |row|
        source = row.each_with_object({}) { |(key, value), object| object[key.to_s] = value }
        headers.each_with_object({}) { |header, object| object[header] = source[header] }
      end
      self.class.new(headers, rows)
    end

    def aggregation_values(column, &block)
      if column.nil?
        block ? @rows.map { |row| block.call(row) } : []
      else
        column_name = column.to_s
        raise ArgumentError, "unknown column: #{column_name}" unless @headers.include?(column_name)
        @rows.map do |row|
          value = row[column_name]
          block ? block.call(value) : value
        end
      end
    end

    def to_number(value)
      if Condition.integer_string?(value)
        Integer(value.to_s.strip, 10)
      else
        Float(value.to_s.strip)
      end
    end

    def stable_sort(rows, direction, &key)
      indexed = rows.each_with_index.to_a
      ordered =
        if direction == :asc
          indexed.sort do |(left_row, left_index), (right_row, right_index)|
            comparison = compare_sort_values(key.call(left_row), key.call(right_row), :asc)
            comparison.zero? ? left_index <=> right_index : comparison
          end
        else
          indexed.sort do |(left_row, left_index), (right_row, right_index)|
            comparison = compare_sort_values(key.call(left_row), key.call(right_row), :desc)
            comparison.zero? ? left_index <=> right_index : comparison
          end
        end
      ordered.map(&:first)
    end

    def compare_sort_values(left, right, direction)
      if left.nil? && right.nil?
        0
      elsif left.nil?
        direction == :asc ? 1 : -1
      elsif right.nil?
        direction == :asc ? -1 : 1
      else
        comparison =
          if Condition.numeric?(left) && Condition.numeric?(right)
            if Condition.integer_string?(left) && Condition.integer_string?(right)
              Integer(left.to_s.strip, 10) <=> Integer(right.to_s.strip, 10)
            else
              Float(left.to_s.strip) <=> Float(right.to_s.strip)
            end
          else
            left.to_s <=> right.to_s
          end
        comparison = 0 if comparison.nil?
        direction == :desc ? -comparison : comparison
      end
    end
  end
end
