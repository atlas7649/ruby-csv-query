require "minitest/autorun"
require "csv_query"

class TestJoinRobustness < Minitest::Test
  def test_inner_join_nil_target_with_on_returns_empty
    left = CsvQuery::Table.from_csv("id,name\n1,Alice\n2,Bob\n")
    result = left.join(nil, on: "id")
    assert_equal %w[id name], result.headers
    assert_equal 0, result.rows.size
  end

  def test_left_join_nil_target_with_on_keeps_left_rows
    left = CsvQuery::Table.from_csv("id,name\n1,Alice\n2,Bob\n")
    result = left.left_join(nil, on: "id")
    assert_equal 2, result.rows.size
    assert_equal %w[Alice Bob], result.rows.map { |r| r["name"] }
  end

  def test_join_nil_target_without_key_raises_no_common_column
    left = CsvQuery::Table.from_csv("id,name\n1,Alice\n")
    assert_raises(ArgumentError) { left.join(nil) }
  end
end
