require "minitest/autorun"
require "csv_query"
require "stringio"

class TestDelimiter < Minitest::Test
  def test_from_csv_custom_delimiter
    t = CsvQuery::Table.from_csv("name\tage\nAlice\t30\n", col_sep: "\t")
    assert_equal %w[name age], t.headers
    assert_equal "Alice", t.rows.first["name"]
    assert_equal "30", t.rows.first["age"]
  end

  def test_from_file_io
    io = StringIO.new("name,age\nAlice,30\n")
    t = CsvQuery::Table.from_file(io)
    assert_equal 1, t.rows.size
    assert_equal "Alice", t.rows.first["name"]
  end

  def test_formatter_csv_col_sep
    t = CsvQuery::Table.from_csv("name,age\nAlice,30\n")
    out = CsvQuery::Formatters.format(t, "csv", col_sep: ";")
    assert_includes out, "name;age"
    assert_includes out, "Alice;30"
  end
end
