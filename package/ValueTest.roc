import Array
import DataType
import Host
import Ipc
import Value
import "../tests/ipc/probe3.arrow" as probe3 : List(U8)

## Tests of `Value`: one value of every Arrow type that has one, NULL rows,
## offsets, and a real record batch.
ValueTest :: [].{}

array : DataType, U64, List(Host.Buffer), List(Host.Array) -> Array
array = |dt, rows, buffers, children| {
	host : Host.Array
	host = { length: rows.to_i64_wrap(), null_count: -1, offset: 0, buffers, children, dictionary: [] }
	Array.from_host(host, dt) ?? crash "import ${Str.inspect(dt)}"
}

# Rows 0 and 2 of a fixed-width column of three rows whose row 1 is NULL.
ends : DataType, Host.Buffer -> (Value, Value)
ends = |dt, buffer| {
	arr = array(dt, 3, [U8s([0b101]), buffer], [])
	expect arr.len() == 3 and Value.at(arr, 1) == Null and Value.at(arr, 3) == Null
	(Value.at(arr, 0), Value.at(arr, 2))
}

expect ends(Boolean, U8s([0b001])) == (Bool(Bool.True), Bool(Bool.False))
expect ends(Int8, I8s([I8.lowest, 0, 7])) == (Int(-128), Int(7))
expect ends(Int16, I16s([I16.lowest, 0, 7])) == (Int(-32_768), Int(7))
expect ends(Int32, I32s([I32.lowest, 0, 7])) == (Int(-2_147_483_648), Int(7))
expect ends(Int64, I64s([I64.lowest, 0, 7])) == (Int(-9_223_372_036_854_775_808), Int(7))
expect ends(UInt8, U8s([U8.highest, 0, 7])) == (Int(255), Int(7))
expect ends(UInt16, U16s([U16.highest, 0, 7])) == (Int(65_535), Int(7))
expect ends(UInt32, U32s([U32.highest, 0, 7])) == (Int(4_294_967_295), Int(7))
expect ends(UInt64, U64s([U64.highest, 0, 7])) == (Int(18_446_744_073_709_551_615), Int(7))
expect ends(Float32, F32s([0.5, 0, -2])) == (Float(0.5), Float(-2))
expect ends(Float64, F64s([0.1, 0, -2])) == (Float(0.1), Float(-2))
expect ends(Decimal32({ precision: 9, scale: 2 }), I32s([-5, 0, 3600])) == (Decimal({ unscaled: -5, precision: 9, scale: 2 }), Decimal({ unscaled: 3600, precision: 9, scale: 2 }))
expect ends(Decimal64({ precision: 18, scale: 2 }), I64s([-5, 0, 3600])) == (Decimal({ unscaled: -5, precision: 18, scale: 2 }), Decimal({ unscaled: 3600, precision: 18, scale: 2 }))
expect ends(Decimal128({ precision: 38, scale: 2 }), I128s([-5, 0, 3600])) == (Decimal({ unscaled: -5, precision: 38, scale: 2 }), Decimal({ unscaled: 3600, precision: 38, scale: 2 }))
expect ends(Date32, I32s([-1, 0, 7])) == (Date(-1), Date(7))
expect ends(Date64, I64s([-86_400_000, 0, 604_800_000])) == (Date(-1), Date(7))
expect ends(Time32(Millisecond), I32s([1, 0, 7])) == (Time(1, Millisecond), Time(7, Millisecond))
expect ends(Time64(Nanosecond), I64s([1, 0, 7])) == (Time(1, Nanosecond), Time(7, Nanosecond))
expect ends(Timestamp(Second, "UTC"), I64s([-1, 0, 7])) == (Timestamp({ since_epoch: -1, unit: Second, zone: "UTC" }), Timestamp({ since_epoch: 7, unit: Second, zone: "UTC" }))
expect ends(Duration(Millisecond), I64s([-1, 0, 7])) == (Duration({ count: -1, unit: Millisecond }), Duration({ count: 7, unit: Millisecond }))
expect ends(FixedSizeBinary(2), U8s([1, 2, 0, 0, 3, 4])) == (Bytes([1, 2]), Bytes([3, 4]))
expect ends(Float16, U16s([0, 0, 7])) == (NotRead(Float16), NotRead(Float16))
expect ends(Interval(YearMonth), I32s([0, 0, 7])) == (NotRead(Interval(YearMonth)), NotRead(Interval(YearMonth)))
expect Value.at(Array.nulls(2), 0) == Null

# Text and bytes in every layout; the third row is not valid UTF-8.
offsets32 : Host.Buffer
offsets32 = I32s([0, 3, 3, 5])

offsets64 : Host.Buffer
offsets64 = I64s([0, 3, 3, 5])

data : List(U8)
data = "aé".to_utf8().concat(['b', 0xFF])

# Three inline views: length, then the bytes.
views : Host.Buffer
views = U32s([3, 0x00A9_C361, 0, 0, 0, 0, 0, 0, 2, 0xFF62, 0, 0])

cells : DataType, List(Host.Buffer) -> List(Value)
cells = |dt, buffers| {
	arr = array(dt, 3, [Absent].concat(buffers), [])
	[0, 1, 2].map(|row| Value.at(arr, row))
}

expect [(Utf8, [offsets32, U8s(data)]), (LargeUtf8, [offsets64, U8s(data)]), (Utf8View, [views, I64s([])])].all(|(dt, buffers)| cells(dt, buffers) == [Text("aé"), Text(""), Text("b�")])
expect [(Binary, [offsets32, U8s(data)]), (LargeBinary, [offsets64, U8s(data)]), (BinaryView, [views, I64s([])])].all(|(dt, buffers)| cells(dt, buffers) == [Bytes("aé".to_utf8()), Bytes([]), Bytes(['b', 0xFF])])

# Lists of [1, NULL, 3], through a slice that starts at row 1.
ints : Host.Array
ints = { length: 3, null_count: 1, offset: 0, buffers: [U8s([0b101]), I64s([1, 2, 3])], children: [], dictionary: [] }

int_item : DataType.Field
int_item = DataType.field("item", Int64, Bool.True)

expect [(List(int_item), I32s([0, 1, 1, 3])), (LargeList(int_item), I64s([0, 1, 1, 3]))].all(
	|(dt, offs)| {
		arr = array(dt, 3, [Absent, offs], [ints]).slice(1, 2)
		Value.at(arr, 0) == List([]) and Value.at(arr, 1) == List([Null, Int(3)])
	},
)

expect Value.at(array(FixedSizeList(int_item, 3), 1, [Absent], [ints]), 0) == List([Int(1), Null, Int(3)])

keys : Host.Array
keys = { length: 3, null_count: 0, offset: 0, buffers: [Absent, I32s([0, 1, 2, 3]), U8s("bab".to_utf8())], children: [], dictionary: [] }

# A map keeps the stored order and equal keys; row 0 is NULL over one entry.
expect {
	entries : Host.Array
	entries = { length: 3, null_count: 0, offset: 0, buffers: [Absent], children: [keys, ints], dictionary: [] }
	arr = array(DataType.map_of(Utf8, Int64, Bool.True), 2, [U8s([0b10]), I32s([0, 1, 3])], [entries])
	Value.at(arr, 0) == Null and Value.at(arr, 1) == Map([(Text("a"), Null), (Text("b"), Int(3))])
}

pair : Array
pair = array(Struct([DataType.field("k", Utf8, Bool.False), DataType.field("v", Int64, Bool.True)]), 3, [U8s([0b011])], [keys, ints])

expect Value.at(pair, 0) == Struct([("k", Text("b")), ("v", Int(1))]) and Value.at(pair, 2) == Null
expect Value.at(pair.slice(1, 1), 0) == Struct([("k", Text("a")), ("v", Null)])

# The rows of a batch: at most `limit`, a value for every column.
expect Value.rows(pair, 2) == [[Text("b"), Int(1)], [Text("a"), Null]]
expect Value.rows(pair, 0) == [] and Value.rows(pair, U64.highest).len() == 3 and Value.rows(Array.from_i32s([1]), 1) == []

# A batch that claims many rows with no column costs only the limit.
expect Value.rows(array(Struct([]), I64.highest.to_u64_wrap(), [Absent], []), 2) == [[], []]

# Row 1 of a real answer of arrow-rs, with 15 column types.
expect
	match Ipc.read_stream(probe3) {
		Ok({ schema, batches: [batch, ..] }) => {
			row = schema.names().map2(Value.rows(batch, 2).last() ?? [], |name, value| (name, value))
			row == [
				("id", Int(1)),
				("small", Int(1)),
				("tiny", Int(1)),
				("ratio", Float(1)),
				("amount", Decimal({ unscaled: 100, precision: 10, scale: 2 })),
				("name", Text("1")),
				("flag", Bool(Bool.True)),
				("ts", Timestamp({ since_epoch: 1_000, unit: Microsecond, zone: "" })),
				("d", Date(1)),
				("t", Time(1_000_000, Nanosecond)),
				("tags", List([Text("0")])),
				("attrs", Map([])),
				("bin", Bytes([0])),
				("v", Null),
				("pair", Struct([("a", Int(1)), ("b", Text("1"))])),
			]
		}
		_ => Bool.False
	}
