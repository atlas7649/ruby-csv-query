require "csv"

module CsvQuery
  class Table
    include Enumerable

    attr_reader :headers, :rows

    def initialize(headers = [], rows = [])
      @headers = (headers || []).map(&:to_s)
      @rows = (rows || []).map { |row| normalize_row(row) }
    end

    def self.from_csv(text, **options)
      text = text.to_s.sub(/\A\uFEFF/, "")
      return new([], []) if text.strip.empty?
      parse_options = { headers: true }.merge(options)
      parse_options.delete_if { |_, value| value.nil? }
      parsed = CSV.parse(text, **parse_options)
      unless parsed.is_a?(CSV::Table)
        return new([], []) if parsed.nil? || parsed.empty?
        headers = parsed.first.map { |value| value.to_s }
        rows = parsed.drop(1).map do |record|
          headers.each_with_index.each_with_object({}) do |(header, index), obj|
            obj[header] = record[index]
          end
        end
        return new(headers, rows)
      end
      headers = (parsed.headers || []).map(&:to_s)
      rows = parsed.map do |record|
        headers.each_with_object({}) { |header, obj| obj[header] = record[header] }
      end
      new(headers, rows)
    end

    def self.from_file(path, **options)
      if path.nil? || path == "-"
        from_csv($stdin.read, **options)
      elsif path.respond_to?(:read)
        from_csv(path.read, **options)
      else
        from_csv(File.read(path), **options)
      end
    end

    def self.concat(*tables)
      normalized = tables.flat_map do |table|
        table.is_a?(Array) ? table : [table]
      end
      normalized.reduce(new([], [])) { |result, table| result.concat(table) }
    end

    def select(arg = nil, &block)
      if block_given? && arg.nil?
        return self.class.new(headers, rows.select { |row| block.call(row) })
      end

      cols = arg.is_a?(Array) ? arg.map(&:to_s) : [arg.to_s]
      if cols.size == 1 && cols.first.include?(",") && !headers.include?(cols.first)
        cols = cols.first.split(",").map(&:strip)
      end
      unknown = cols - headers
      raise ArgumentError, "unknown column: #{unknown.first}" unless unknown.empty?

      new_rows = rows.map { |row| cols.each_with_object({}) { |col, obj| obj[col] = row[col] } }
      self.class.new(cols, new_rows)
    end

    def where(expr = nil, &block)
      if block_given? && expr.nil?
        return self.class.new(headers, rows.select { |row| block.call(row) })
      end
      if expr.is_a?(Proc)
        return self.class.new(headers, rows.select { |row| expr.call(row) })
      end
      condition = Condition.parse(expr, headers)
      self.class.new(headers, rows.select { |row| condition.call(row) })
    end

    alias filter where

    def reject(expr = nil, &block)
      if block_given? && expr.nil?
        return self.class.new(headers, rows.reject { |row| block.call(row) })
      end
      if expr.is_a?(Proc)
        return self.class.new(headers, rows.reject { |row| expr.call(row) })
      end
      condition = Condition.parse(expr, headers)
      self.class.new(headers, rows.reject { |row| condition.call(row) })
    end

    def find(expr = nil, &block)
      if expr.nil? && !block_given?
        return rows.first&.dup
      end
      if block_given? && expr.nil?
        return rows.find { |row| block.call(row) }&.dup
      end
      if expr.is_a?(Proc)
        return rows.find { |row| expr.call(row) }&.dup
      end
      condition = Condition.parse(expr, headers)
      rows.find { |row| condition.call(row) }&.dup
    end

    def sort_by(col = nil, dir = :asc, &block)
      if block_given? && !col.nil? && %w[asc desc].include?(col.to_s.downcase) && (col.is_a?(Symbol) || !headers.include?(col.to_s))
        dir = col
        col = nil
      end

      if !block_given? && !col.nil?
        name = col.to_s
        raise ArgumentError, "unknown column: #{col}" unless headers.include?(name)
      end

      direction = dir.to_s.downcase == "desc" ? :desc : :asc
      key_proc =
        if block_given?
          block
        elsif col.nil?
          ->(_row) { nil }
        else
          c = col.to_s
          ->(row) { row[c] }
        end

      indexed = rows.each_with_index.map { |row, index| [row, index] }
      sorted = indexed.sort do |(left_row, left_index), (right_row, right_index)|
        comparison = compare_sort_values(key_proc.call(left_row), key_proc.call(right_row))
        comparison = -comparison if direction == :desc
        comparison.zero? ? left_index <=> right_index : comparison
      end
      self.class.new(headers, sorted.map(&:first))
    end

    def distinct
      seen = {}
      kept = rows.select do |row|
        key = headers.map { |header| row[header] }
        if seen.key?(key)
          false
        else
          seen[key] = true
          true
        end
      end
      self.class.new(headers, kept)
    end

    def limit(n)
      return self.class.new(headers, rows) if n.nil?
      count = n.to_i
      return self.class.new(headers, []) if count < 0
      self.class.new(headers, rows.first(count))
    end

    def offset(n)
      return self.class.new(headers, rows) if n.nil?
      count = n.to_i
      return self.class.new(headers, rows) if count < 0
      self.class.new(headers, rows.drop(count))
    end

    def head(n = nil)
      return self.class.new(headers, rows) if n.nil?
      count = n.to_i
      return self.class.new(headers, []) if count < 0
      self.class.new(headers, rows.first(count))
    end

    def tail(n = nil)
      return self.class.new(headers, rows) if n.nil?
      count = n.to_i
      return self.class.new(headers, []) if count < 0
      self.class.new(headers, rows.last(count))
    end

    def slice(offset, length = nil)
      if offset.nil? && length.nil?
        return self.class.new(headers, rows.map(&:dup))
      end
      if offset.is_a?(Range)
        return self.class.new(headers, rows[offset] || [])
      end
      if length.nil?
        start = offset.nil? ? 0 : offset.to_i
        return self.class.new(headers, rows[start..] || [])
      end
      start = offset.nil? ? 0 : offset.to_i
      len = length.to_i
      return self.class.new(headers, []) if len < 0
      self.class.new(headers, rows[start, len] || [])
    end

    def reverse
      self.class.new(headers, rows.reverse)
    end

    def concat(*others)
      tables = others.flat_map { |other| concat_targets(other) }
      combined_headers = (headers + tables.flat_map(&:headers)).each_with_object([]) do |header, acc|
        acc << header unless acc.include?(header)
      end

      combined_rows = (rows + tables.flat_map(&:rows)).map do |row|
        source = row.is_a?(Hash) ? row : {}
        combined_headers.each_with_object({}) do |header, obj|
          if source.key?(header)
            obj[header] = source[header]
          elsif source.key?(header.to_sym)
            obj[header] = source[header.to_sym]
          else
            obj[header] = nil
          end
        end
      end

      self.class.new(combined_headers, combined_rows)
    end

    alias + concat
    alias append concat
    alias concat_rows concat

    def pluck(col)
      name = col.to_s
      raise ArgumentError, "unknown column: #{col}" unless headers.include?(name)
      rows.map { |row| row[name] }
    end

    def count(col = nil, &block)
      if block_given? && col.nil?
        return rows.count { |row| block.call(row) }
      end
      if col.nil?
        return rows.size
      end
      name = col.to_s
      raise ArgumentError, "unknown column: #{col}" unless headers.include?(name)
      if block_given?
        rows.count { |row| block.call(row[name]) }
      else
        rows.count { |row| !row[name].nil? }
      end
    end

    alias size count
    alias length count

    def empty?
      rows.empty?
    end

    def to_a
      rows.map(&:dup)
    end

    def each(&block)
      return enum_for(:each) unless block_given?
      rows.each { |row| block.call(row) }
      self
    end

    def sum(col = nil, &block)
      values = collect_values(col, &block).reject(&:nil?)
      return 0 if values.empty?
      numbers = values.map { |value| to_number(value) }
      numbers.sum(0)
    end

    def average(col = nil, &block)
      values = collect_values(col, &block).reject(&:nil?)
      return nil if values.empty?
      numbers = values.map { |value| to_number(value) }
      numbers.sum(0).to_f / numbers.size
    end

    alias avg average
    alias min minimum
    alias max maximum

    def minimum(col = nil, &block)
      values = collect_values(col, &block).reject(&:nil?)
      return nil if values.empty?
      values.min { |a, b| compare_sort_values(a, b) }
    end

    def maximum(col = nil, &block)
      values = collect_values(col, &block).reject(&:nil?)
      return nil if values.empty?
      values.max { |a, b| compare_sort_values(a, b) }
    end

    def group_by(col = nil, &block)
      if !block_given? && !col.nil?
        name = col.to_s
        raise ArgumentError, "unknown column: #{col}" unless headers.include?(name)
      end

      groups = Hash.new { |hash, key| hash[key] = [] }
      rows.each do |row|
        key = block_given? ? block.call(row) : row[col.to_s]
        groups[key] << row.dup
      end
      groups.transform_values { |group_rows| self.class.new(headers, group_rows) }
    end

    def join(other, on: nil, left_on: nil, right_on: nil, type: :inner)
      perform_join(other, type: type, on: on, left_on: left_on, right_on: right_on)
    end

    def left_join(other, on: nil, left_on: nil, right_on: nil)
      perform_join(other, type: :left, on: on, left_on: left_on, right_on: right_on)
    end

    def right_join(other, on: nil, left_on: nil, right_on: nil)
      perform_join(other, type: :right, on: on, left_on: left_on, right_on: right_on)
    end

    def full_join(other, on: nil, left_on: nil, right_on: nil)
      perform_join(other, type: :full, on: on, left_on: left_on, right_on: right_on)
    end

    def first(n = nil)
      if n.nil?
        rows.first&.dup
      else
        count = n.to_i
        return self.class.new(headers, []) if count < 0
        self.class.new(headers, rows.first(count))
      end
    end

    def last(n = nil)
      if n.nil?
        rows.last&.dup
      else
        count = n.to_i
        return self.class.new(headers, []) if count < 0
        self.class.new(headers, rows.last(count))
      end
    end

    alias take limit
    alias skip offset
    alias drop offset

    private

    def concat_targets(other)
      case other
      when nil
        [self.class.new(headers, [])]
      when self.class
        [other]
      when Hash
        [self.class.new(other.keys.map(&:to_s), [other])]
      when Array
        other.flat_map { |item| concat_targets(item) }
      else
        raise ArgumentError, "concat target must be a Table, Hash, Array, or nil"
      end
    end

    def normalize_row(row)
      if row.is_a?(Array)
        return headers.each_with_index.each_with_object({}) do |(header, index), obj|
          obj[header] = index < row.length ? row[index] : nil
        end
      end

      source = row.is_a?(Hash) ? row : {}
      headers.each_with_object({}) do |header, obj|
        if source.key?(header)
          obj[header] = source[header]
        elsif source.key?(header.to_sym)
          obj[header] = source[header.to_sym]
        else
          obj[header] = nil
        end
      end
    end

    def collect_values(col, &block)
      if col.nil? && !block_given?
        []
      elsif col.nil?
        rows.map { |row| block.call(row) }
      else
        name = col.to_s
        raise ArgumentError, "unknown column: #{col}" unless headers.include?(name)
        if block_given?
          rows.map { |row| block.call(row[name]) }
        else
          rows.map { |row| row[name] }
        end
      end
    end

    def to_number(value)
      return value if value.is_a?(Numeric)
      return Integer(value.to_s.strip, 10) if Condition.integer_string?(value)
      return Float(value) if Condition.numeric?(value)
      value
    end

    def compare_sort_values(left, right)
      return 0 if left.nil? && right.nil?
      return -1 if left.nil?
      return 1 if right.nil?
      if Condition.numeric?(left) && Condition.numeric?(right)
        if Condition.integer_string?(left) && Condition.integer_string?(right)
          Integer(left.to_s.strip, 10) <=> Integer(right.to_s.strip, 10)
        else
          Float(left) <=> Float(right)
        end
      else
        (left.to_s <=> right.to_s) || 0
      end
    rescue ArgumentError, TypeError
      0
    end

    def join_key_value(value)
      value.nil? ? nil : value.to_s
    end

    def perform_join(other, type:, on:, left_on:, right_on:)
      join_type = type.to_s.downcase.to_sym
      raise ArgumentError, "unknown join type: #{type}" unless %i[inner left right full].include?(join_type)

      if other.is_a?(Hash)
        other = [other]
      end
      if other.nil?
        key = (right_on || on || left_on)&.to_s
        other = key ? self.class.new([key], []) : self.class.new([], [])
      end

      left_key = (left_on || on)&.to_s
      right_key = (right_on || on)&.to_s

      if other.is_a?(Array) && other.empty?
        key = (right_on || on || left_on)&.to_s
        other = key ? self.class.new([key], []) : other
      end
      if other.is_a?(self.class) && other.headers.empty?
        key = (right_on || on || left_on)&.to_s
        other = key ? self.class.new([key], []) : other
      end

      other_table = normalize_join_target(other)

      if left_key.nil? || right_key.nil?
        common = headers & other_table.headers
        if common.empty?
          raise ArgumentError, "no common column to join on"
        end
        if left_key.nil?
          if right_key && headers.include?(right_key)
            left_key = right_key
          else
            left_key = common.first.to_s
          end
        end
        if right_key.nil?
          if left_key && other_table.headers.include?(left_key)
            right_key = left_key
          else
            right_key = common.first.to_s
          end
        end
      end

      raise ArgumentError, "unknown join key: #{left_key}" unless headers.include?(left_key)
      raise ArgumentError, "unknown join key: #{right_key}" unless other_table.headers.include?(right_key)

      used_names = headers.dup
      added_names = []
      right_map = {}
      other_table.headers.each do |header|
        next if header == right_key && header != left_key
        next if header == left_key && header == right_key
        output_name =
          if used_names.include?(header)
            candidate = "#{header}_right"
            candidate = "#{candidate}_right" while used_names.include?(candidate)
            candidate
          else
            header
          end
        added_names << output_name
        used_names << output_name
        right_map[header] = output_name
      end
      result_headers = headers + added_names

      right_by_key = Hash.new { |hash, key| hash[key] = [] }
      other_table.rows.each { |row| right_by_key[join_key_value(row[right_key])] << row }

      result_rows = []

      case join_type
      when :inner
        rows.each do |left_row|
          (right_by_key[join_key_value(left_row[left_key])] || []).each do |right_row|
            result_rows << merge_join_row(left_row, right_row, result_headers, headers, right_map, left_key, right_key)
          end
        end
      when :left
        rows.each do |left_row|
          matches = right_by_key[join_key_value(left_row[left_key])] || []
          if matches.empty?
            result_rows << merge_join_row(left_row, nil, result_headers, headers, right_map, left_key, right_key)
          else
            matches.each do |right_row|
              result_rows << merge_join_row(left_row, right_row, result_headers, headers, right_map, left_key, right_key)
            end
          end
        end
      when :right
        other_table.rows.each do |right_row|
          matches = rows.select { |left_row| join_key_value(left_row[left_key]) == join_key_value(right_row[right_key]) }
          if matches.empty?
            result_rows << merge_join_row(nil, right_row, result_headers, headers, right_map, left_key, right_key)
          else
            matches.each do |left_row|
              result_rows << merge_join_row(left_row, right_row, result_headers, headers, right_map, left_key, right_key)
            end
          end
        end
      when :full
        rows.each do |left_row|
          matches = right_by_key[join_key_value(left_row[left_key])] || []
          if matches.empty?
            result_rows << merge_join_row(left_row, nil, result_headers, headers, right_map, left_key, right_key)
          else
            matches.each do |right_row|
              result_rows << merge_join_row(left_row, right_row, result_headers, headers, right_map, left_key, right_key)
            end
          end
        end
        other_table.rows.each do |right_row|
          matches = rows.select { |left_row| join_key_value(left_row[left_key]) == join_key_value(right_row[right_key]) }
          next unless matches.empty?
          result_rows << merge_join_row(nil, right_row, result_headers, headers, right_map, left_key, right_key)
        end
      end

      self.class.new(result_headers, result_rows)
    end

    def normalize_join_target(other)
      return other if other.is_a?(self.class)
      return self.class.new([], []) if other.nil?
      if other.is_a?(Hash)
        other = [other]
      end
      unless other.is_a?(Array)
        raise ArgumentError, "join target must be a Table or Array"
      end
      join_headers = other.flat_map do |row|
        row.is_a?(Hash) ? row.keys.map(&:to_s) : []
      end.uniq
      join_rows = other.map do |row|
        source = row.is_a?(Hash) ? row : {}
        join_headers.each_with_object({}) do |header, obj|
          if source.key?(header)
            obj[header] = source[header]
          elsif source.key?(header.to_sym)
            obj[header] = source[header.to_sym]
          else
            obj[header] = nil
          end
        end
      end
      self.class.new(join_headers, join_rows)
    end

    def merge_join_row(left_row, right_row, result_headers, left_headers, right_map, left_key = nil, right_key = nil)
      out = result_headers.each_with_object({}) { |header, obj| obj[header] = nil }
      if left_row
        left_headers.each { |header| out[header] = left_row[header] }
      end
      if right_row
        right_map.each { |original, output| out[output] = right_row[original] }
        if left_row.nil? && left_key
          key = right_key || left_key
          if right_row.key?(key.to_s)
            out[left_key] = right_row[key.to_s]
          elsif right_row.key?(key.to_sym)
            out[left_key] = right_row[key.to_sym]
          end
        end
      end
      out
    end
  end
end
