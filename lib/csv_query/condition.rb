module CsvQuery
  class Condition
    OPS = [">=", "<=", "!=", "<>", "==", "=", ">", "<", "contains", "starts_with", "ends_with", "=~", "~", "not in", "in"].freeze

    def self.parse(expr, headers)
      expr = expr.to_s.strip
      headers = (headers || []).map(&:to_s)
      # Try longest operators first. Keep the original OPS order as a stable
      # tie-breaker so equal-length operators are always tried consistently.
      ordered_ops = OPS.each_with_index.sort_by { |op, i| [-op.length, i] }.map(&:first)

      # Prefer columns that are actually present. This prevents a value that
      # contains operator characters from being mistaken for part of the column.
      headers.sort_by { |h| -h.length }.each do |col|
        next if col.empty?
        [col, "\"#{col}\"", "'#{col}'"].each do |needle|
          ordered_ops.each do |op|
            re = /\A\s*#{Regexp.escape(needle)}\s*#{Regexp.escape(op)}\s*(.*)\s*\z/im
            m = expr.match(re)
            next unless m
            val = unquote(m[1].strip)
            return ->(row) { compare(row[col], op.downcase, val) }
          end
        end
      end

      unknown_column = nil
      ordered_ops.each do |op|
        re = /\A\s*(.+?)\s*#{Regexp.escape(op)}\s*(.*)\s*\z/im
        m = expr.match(re)
        next unless m
        col = unquote(m[1].strip)
        val = unquote(m[2].strip)
        unless headers.include?(col)
          unknown_column ||= col
          next
        end
        return ->(row) { compare(row[col.to_s], op.downcase, val) }
      end

      raise ArgumentError, "unknown column: #{unknown_column}" if unknown_column
      raise ArgumentError, "invalid condition: #{expr}"
    end

    def self.compare(actual, op, expected)
      op = op.to_s.downcase
      case op
      when "=", "==" then eq?(actual, expected)
      when "!=", "<>" then !eq?(actual, expected)
      when ">", "<", ">=", "<=" then numeric_compare(actual, expected, op)
      when "contains" then actual.to_s.downcase.include?(expected.to_s.downcase)
      when "starts_with" then actual.to_s.downcase.start_with?(expected.to_s.downcase)
      when "ends_with" then actual.to_s.downcase.end_with?(expected.to_s.downcase)
      when "=~", "~" then regex_match?(actual, expected)
      when "in" then in_list?(actual, expected)
      when "not in" then !in_list?(actual, expected)
      else false
      end
    end

    def self.in_list?(actual, expected)
      values = parse_list(expected)
      values.any? { |v| eq?(actual, v) }
    end

    def self.parse_list(value)
      s = value.to_s.strip
      s = s[1..-2].strip if s.length >= 2 && s.start_with?("(") && s.end_with?(")")
      return [""] if s.empty?
      s.split(",").map { |part| unquote(part.strip) }
    end

    def self.eq?(a, b)
      if numeric?(a) && numeric?(b)
        if integer_string?(a) && integer_string?(b)
          Integer(a.to_s.strip, 10) == Integer(b.to_s.strip, 10)
        else
          Float(a) == Float(b)
        end
      else
        a.to_s == b.to_s
      end
    end

    def self.numeric_compare(a, b, op)
      return false if a.nil? || b.nil?

      if numeric?(a) && numeric?(b)
        cmp = if integer_string?(a) && integer_string?(b)
                Integer(a.to_s.strip, 10) <=> Integer(b.to_s.strip, 10)
              else
                Float(a) <=> Float(b)
              end
      else
        cmp = (a.to_s <=> b.to_s) || 0
      end
      cmp = 0 if cmp.nil?
      case op
      when ">" then cmp > 0
      when "<" then cmp < 0
      when ">=" then cmp >= 0
      when "<=" then cmp <= 0
      else false
      end
    end

    def self.numeric?(v)
      return false if v.nil?
      return true if integer_string?(v)
      Float(v.to_s.strip).finite?
    rescue ArgumentError, TypeError
      false
    end

    def self.integer_string?(v)
      !v.nil? && v.to_s.strip.match?(/\A[+-]?\d+\z/)
    end

    def self.regex_match?(actual, expected)
      actual.to_s.match?(Regexp.new(expected.to_s))
    rescue RegexpError, ArgumentError, Encoding::CompatibilityError, EncodingError
      false
    end

    def self.unquote(s)
      return "" if s.nil?
      s = s.to_s.strip
      if s.length >= 2 && ((s.start_with?("\"") && s.end_with?("\"")) || (s.start_with?("'") && s.end_with?("'")))
        s[1..-2]
      else
        s
      end
    end
  end
end
