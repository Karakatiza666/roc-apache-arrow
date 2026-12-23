import Array
import BinaryColumn
import BoolColumn
import DataType exposing [Field]
import Decimal
import Duration
import ListColumn
import MapColumn
import PrimitiveColumn
import StructColumn
import TimeUnit
import Timestamp

## One cell of a column as a Roc value, for a schema known only at run time: a
## table view, an export to another format. Every layout of a kind gives the
## same tag, so a caller matches on what a value is, not on how it is stored.
##
## This copies each value. For a schema known at compile time, use the column
## views, or `ArrowEncoding.decode_row` for records.
Value := [
	Null,
	Bool(Bool),

	## Int8 .. Int64 and UInt8 .. UInt64.
	Int(I128),

	## Float32 and Float64.
	Float(F64),

	## Decimal32, Decimal64 and Decimal128. The digits are not checked against
	## the precision.
	Decimal(Decimal),

	## Utf8, LargeUtf8 and Utf8View. A byte that is not valid UTF-8 becomes the
	## replacement character.
	Text(Str),

	## Binary, LargeBinary, BinaryView and FixedSizeBinary.
	Bytes(List(U8)),

	## Date32 and Date64: days since 1970-01-01. `Date32.days_to_str` is its text.
	Date(I64),

	## Time32 and Time64: a count since midnight. `TimeUnit.clock_str` is its text.
	Time(I64, TimeUnit),
	Timestamp(Timestamp),
	Duration(Duration),

	## List, LargeList and FixedSizeList.
	List(List(Value)),

	## Key and value of each entry, in stored order.
	Map(List((Value, Value))),
	Struct(List((Str, Value))),

	## A value of a type that this module does not read: Float16, Decimal256 and
	## Interval.
	NotRead(DataType),
].{

	## Derived structural equality: `==` and `!=`.
	is_eq : _

	## Row `row` of a column. `Null` at a NULL row and past the end.
	at : Array, U64 -> Value
	at = |arr, row|
		if !arr.is_valid(row) {
			Null
		} else {
			dt = arr.data_type()
			match dt {
				Null => Null
				Boolean => cell(BoolColumn.from_array(arr), dt, |c| Bool(c.at(row)))
				Int8 => cell(PrimitiveColumn.i8(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				Int16 => cell(PrimitiveColumn.i16(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				Int32 => cell(PrimitiveColumn.i32(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				Int64 => cell(PrimitiveColumn.i64(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				UInt8 => cell(PrimitiveColumn.u8(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				UInt16 => cell(PrimitiveColumn.u16(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				UInt32 => cell(PrimitiveColumn.u32(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				UInt64 => cell(PrimitiveColumn.u64(arr), dt, |c| Int(c.at(row, 0).to_i128()))
				Float32 => cell(PrimitiveColumn.f32(arr), dt, |c| Float(c.at(row, 0).to_f64()))
				Float64 => cell(PrimitiveColumn.f64(arr), dt, |c| Float(c.at(row, 0)))
				Decimal32({ precision, scale }) => cell(PrimitiveColumn.i32(arr), dt, |c| Decimal({ unscaled: c.at(row, 0).to_i128(), precision, scale }))
				Decimal64({ precision, scale }) => cell(PrimitiveColumn.i64(arr), dt, |c| Decimal({ unscaled: c.at(row, 0).to_i128(), precision, scale }))
				Decimal128({ precision, scale }) => cell(PrimitiveColumn.i128(arr), dt, |c| Decimal({ unscaled: c.at(row, 0), precision, scale }))
				# Not `Utf8Column`: it checks the whole column, here again for each cell.
				Utf8 | LargeUtf8 | Utf8View => cell(BinaryColumn.from_array(arr), dt, |c| Text(Str.from_utf8_lossy(c.bytes_at(row))))
				Binary | LargeBinary | BinaryView | FixedSizeBinary(_) => cell(BinaryColumn.from_array(arr), dt, |c| Bytes(c.bytes_at(row)))
				Date32 => cell(PrimitiveColumn.i32(arr), dt, |c| Date(c.at(row, 0).to_i64()))
				Date64 => cell(PrimitiveColumn.i64(arr), dt, |c| Date(c.at(row, 0).div_floor_by(86_400_000)))
				Time32(unit) => cell(PrimitiveColumn.i32(arr), dt, |c| Time(c.at(row, 0).to_i64(), unit))
				Time64(unit) => cell(PrimitiveColumn.i64(arr), dt, |c| Time(c.at(row, 0), unit))
				Timestamp(unit, zone) => cell(PrimitiveColumn.i64(arr), dt, |c| Timestamp({ since_epoch: c.at(row, 0), unit, zone }))
				Duration(unit) => cell(PrimitiveColumn.i64(arr), dt, |c| Duration({ count: c.at(row, 0), unit }))
				List(_) | LargeList(_) | FixedSizeList(_, _) =>
					cell(
						ListColumn.from_array(arr),
						dt,
						|c| {
							items = c.values()
							List(over(c.range_at(row), |i| Value.at(items, i)))
						},
					)
				Map(_, _) =>
					cell(
						MapColumn.from_array(arr),
						dt,
						|c| {
							keys = c.keys()
							items = c.items()
							range = c.range(row) ?? { start: 0, len: 0 }
							Map(over(range, |i| (Value.at(keys, i), Value.at(items, i))))
						},
					)
				Struct(fields) => cell(StructColumn.from_array(arr), dt, |_| Struct(fields.map2(arr.children(), |field, kid| (field.name, Value.at(kid, row)))))
				_ => NotRead(dt)
			}
		}

	## The first `limit` rows of a record batch, each with one value per column,
	## in schema order (`Schema.names`). A batch that claims more rows than
	## `limit` costs nothing more. No rows for an array that is not a Struct.
	rows : Array, U64 -> List(List(Value))
	rows = |batch, limit|
		match StructColumn.from_array(batch) {
			Ok(_) => {
				columns = batch.children()
				count = if (batch.len() > limit) limit else batch.len()
				over({ start: 0, len: count }, |row| columns.map(|column| Value.at(column, row)))
			}
			Err(_) => []
		}
}

# The value from a view. An `Array` is checked at import, so its layout fits its type.
cell : Try(view, [TypeMismatch(DataType)]), DataType, (view -> Value) -> Value
cell = |view, dt, read| match view {
	Ok(v) => read(v)
	Err(TypeMismatch(_)) => NotRead(dt)
}

over : { start : U64, len : U64 }, (U64 -> a) -> List(a)
over = |{ start, len }, read| List.repeat(0.U8, len).map_with_index(|_, i| read(start + i))
