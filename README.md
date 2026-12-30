# ruby-csv-query

A small, dependency-free Ruby command-line tool and library for querying CSV
files. Select columns, filter rows with simple conditions, sort, deduplicate,
limit, count, and render results as an aligned table, CSV, or JSON.

No external gems are required; only the Ruby standard library is used.

## Installation

Clone the repository and make the CLI executable:

```sh
git clone https://github.com/atlas7649/ruby-csv-query.git
cd ruby-csv-query
chmod +x bin/csvq
```

Optionally symlink `bin/csvq` onto your `PATH`.

## Usage

```sh
# Print a CSV as an aligned table
csvq data.csv

# Select columns
csvq data.csv --select name,age

# Filter rows (repeatable, combined with AND)
csvq data.csv --where "age >= 30" --where "city contains york"

# Filter by a set of values
csvq data.csv --where "city in (NYC, LA)"
csvq data.csv --where "city not in NYC,LA"

# Exclude rows (repeatable)
csvq data.csv --reject "city = LA"

# Sort (append :desc for descending)
csvq data.csv --sort age:desc

# Distinct rows, limited
csvq data.csv --distinct --limit 5

# Take the first or last rows
csvq data.csv --head 5
csvq data.csv --tail 5

# Reverse row order
csvq data.csv --reverse

# Count matching rows
csvq data.csv --where "status = active" --count

# Aggregate a numeric column
csvq data.csv --sum age
csvq data.csv --avg age
csvq data.csv --min age
csvq data.csv --max age

# Output formats
csvq data.csv --format csv
csvq data.csv --format json
csvq data.csv --format jsonl
csvq data.csv --format json --pretty

# Read from stdin
cat data.csv | csvq - --select name
```

### Condition syntax

`COLUMN OP VALUE`, where `OP` is one of `=`, `==`, `!=`, `<>`, `>`, `<`,
`>=`, `<=`, `contains`, `starts_with`, `ends_with`, `=~`. Values may be
quoted with single or double quotes. Comparisons are numeric when both sides
parse as numbers. An empty unquoted value is allowed, for example `name =`.

For membership tests use `in` or `not in` with a comma-separated list of
values, optionally wrapped in parentheses: `city in NYC,LA` or
`city in ("New York", LA)`. Quoted list items may themselves contain commas,
such as `city in ("New York, NY", LA)`.

## Library usage

```ruby
require "csv_query"

table = CsvQuery::Table.from_file("data.csv")
result = table.select(%w[name age])
             .where("age >= 30")
             .where { |row| row["city"].to_s.downcase.include?("y") }
             .reject("city = LA")
             .sort_by("age", :desc)
             .limit(10)
             .reverse
puts CsvQuery::Formatters.format(result, "json")
```

`Table#where` accepts either a condition string or a block. `Table#reject`
and `Table#find` support the same forms. `Table#sort_by` also accepts a
block for custom ordering.

`Table#head(n)` and `Table#tail(n)` return the first or last `n` rows.
`Table#first` returns the first row, or the first `n` rows when given a
count; `Table#last` does the same from the end. `Table#slice(offset, length)`
(or a `Range`) returns a row range. Negative offsets count from the end of
the table. `take`, `skip`, `drop`, and `head` are provided as familiar
aliases for `limit`, `offset`, `offset`, and `limit`. `size` and `length`
alias `count`; `empty?` and `to_a` are also available.

`Table` includes `Enumerable`, so methods such as `each`, `map`, `select`
with a block, `any?`, `all?`, and `count` with a block are available.
Block-filtering helpers return new `Table` objects.

Tables can be combined with SQL-like joins:

```ruby
users = CsvQuery::Table.from_file("users.csv")
orders = CsvQuery::Table.from_file("orders.csv")

users.join(orders, on: "id")
users.left_join(orders, left_on: "user_id", right_on: "id")
users.right_join(orders, on: "id")
users.full_join(orders, on: "id")
```

When both tables share one column name, that column is used automatically.
Right-table columns that would collide with left-table columns are suffixed
with `_right`. Joining an Array of row Hashes is also supported.

Basic aggregation helpers are available for numeric columns:

```ruby
table.sum("age")
table.average("age") # aliased as avg
table.minimum("age")
table.maximum("age")
table.count("age") # counts non-nil values
```

Each aggregation also accepts a block. For `sum` and `average`, the block
receives either the whole row when no column is given or the selected
value when a column is given. `minimum` and `maximum` operate on the
resulting values. `nil` values are ignored by `minimum` and `maximum`.

## Tests

```sh
rake test
# or
ruby -Ilib test/test_table.rb
```

## License

MIT
