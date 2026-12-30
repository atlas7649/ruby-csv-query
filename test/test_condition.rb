require "minitest/autorun"
require "csv_query"

class TestCondition < Minitest::Test
  def test_equality_numeric
    pred = CsvQuery::Condition.parse("age = 30", %w[age name])
    assert pred.call("age" => "30")
    refute pred.call("age" => "25")
  end

  def test_equality_preserves_leading_zeroes
    pred = CsvQuery::Condition.parse("age = 08", %w[age])
    assert pred.call("age" => "8")
    refute pred.call("age" => "9")
  end

  def test_equality_large_integer_precision
    pred = CsvQuery::Condition.parse("id = 9007199254740993", %w[id])
    assert pred.call("id" => "9007199254740993")
    refute pred.call("id" => "9007199254740992")
  end

  def test_inequality
    pred = CsvQuery::Condition.parse("name != Bob", %w[name])
    assert pred.call("name" => "Alice")
    refute pred.call("name" => "Bob")
  end

  def test_starts_ends
    p1 = CsvQuery::Condition.parse("name starts_with Al", %w[name])
    assert p1.call("name" => "Alice")
    p2 = CsvQuery::Condition.parse("name ends_with ce", %w[name])
    assert p2.call("name" => "Alice")
  end

  def test_regex
    pred = CsvQuery::Condition.parse("name =~ ^A", %w[name])
    assert pred.call("name" => "Alice")
    refute pred.call("name" => "Bob")
  end

  def test_quoted_value
    pred = CsvQuery::Condition.parse("city = \"New York\"", %w[city])
    assert pred.call("city" => "New York")
  end

  def test_empty_value
    pred = CsvQuery::Condition.parse("name = ", %w[name])
    assert pred.call("name" => "")
    refute pred.call("name" => "Alice")
  end

  def test_unknown_column_raises
    assert_raises(ArgumentError) do
      CsvQuery::Condition.parse("nope = 1", %w[age])
    end
  end

  def test_in_list
    pred = CsvQuery::Condition.parse("city in NYC,LA", %w[city])
    assert pred.call("city" => "NYC")
    assert pred.call("city" => "LA")
    refute pred.call("city" => "SF")
  end

  def test_in_list_parenthesized
    pred = CsvQuery::Condition.parse('city in ("New York", LA)', %w[city])
    assert pred.call("city" => "New York")
    assert pred.call("city" => "LA")
    refute pred.call("city" => "SF")
  end

  def test_in_list_numeric
    pred = CsvQuery::Condition.parse("age in 25,30", %w[age])
    assert pred.call("age" => "25")
    assert pred.call("age" => "30")
    refute pred.call("age" => "20")
  end

  def test_not_in_list
    pred = CsvQuery::Condition.parse("city not in NYC,LA", %w[city])
    assert pred.call("city" => "SF")
    refute pred.call("city" => "NYC")
    refute pred.call("city" => "LA")
  end
end
