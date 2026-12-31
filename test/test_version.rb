require "minitest/autorun"
require "csv_query"

class TestVersion < Minitest::Test
  def test_version_constant
    assert_equal "0.4.16", CsvQuery::VERSION
  end
end
