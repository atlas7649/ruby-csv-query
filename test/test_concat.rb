require "minitest/autorun"
require "csv_query"

class TestConcat < Minitest::Test
  def test_concat_tables
    left = CsvQuery::Table.from_csv("name,age\nAlice,30\n")
    right = CsvQuery::Table.from_csv("name,age\nBob,25\n")
    result = left.concat(right)
    assert_equal %w[name age], result.headers
    assert_equal %w[Alice Bob], result.rows.map { |r| r["name"] }
  end

  def test_plus_operator
    left = CsvQuery::Table.from_csv("name,age\nAlice,30\n")
    right = CsvQuery::Table.from_csv("name,age\nBob,25\n")
    result = left + right
    assert_equal 2, result.rows.size
  end

  def test_concat_hash_row
    table = CsvQuery::Table.from_csv("name,age\nAlice,30\n")
    result = table.concat("name" => "Bob", "age" => "25")
    assert_equal %w[Alice Bob], result.rows.map { |r| r["name"] }
  end

  def test_concat_mismatched_headers_raises
    left = CsvQuery::Table.from_csv("name,age\nAlice,30\n")
    right = CsvQuery::Table.from_csv("name,city\nBob,NYC\n")
    assert_raises(ArgumentError) { left.concat(right) }
  end

  def test_concat_empty_array
    table = CsvQuery::Table.from_csv("name,age\nAlice,30\n")
    result = table.concat([])
    assert_equal 1, result.rows.size
  end
end
