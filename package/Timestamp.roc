import DataType
import Date32
import TimeUnit

## An instant (or a wall-clock reading when `zone` is empty): a count of
## `unit` since 1970-01-01T00:00:00. The column's `DataType` carries the unit
## and zone; the codec reads the raw count as `I64`.
Timestamp := { since_epoch : I64, unit : TimeUnit, zone : Str }.{

	## Derived structural equality: `==` and `!=`.
	is_eq : _

	## A raw value of a Timestamp column.
	from_raw : I64, DataType -> Try(Timestamp, [TypeMismatch(DataType)])
	from_raw = |raw, dt| match dt {
		Timestamp(unit, zone) => Ok({ since_epoch: raw, unit, zone })
		_ => Err(TypeMismatch(dt))
	}

	## The column type: `Timestamp(unit, zone)`.
	data_type : Timestamp -> DataType
	data_type = |ts| Timestamp(ts.unit, ts.zone)

	## The same instant in another unit; exact or an error.
	to_unit : Timestamp, TimeUnit -> Try(Timestamp, [Overflow, Inexact])
	to_unit = |ts, unit| {
		moved = TimeUnit.convert(ts.since_epoch, ts.unit, unit)?
		Ok({ ..ts, since_epoch: moved, unit })
	}

	## Days since the epoch (floor) and the time of day in `unit`.
	split_day : Timestamp -> { days : I64, time_of_day : I64 }
	split_day = |ts| {
		per_day = ts.unit.per_second() * 86_400
		# `days * per_day` can be below the lowest I64, so the remainder comes from `%`.
		over = ts.since_epoch % per_day
		{ days: ts.since_epoch.div_floor_by(per_day), time_of_day: if (over < 0) over + per_day else over }
	}

	## The ISO 8601 form: `YYYY-MM-DDTHH:MM:SS`, then the fraction of the second
	## without its trailing zeros. With a zone the count is an instant, so the
	## text is the UTC time with `Z`, and `[zone]` (RFC 9557) when the zone is
	## not UTC.
	to_str : Timestamp -> Str
	to_str = |ts| {
		{ days, time_of_day } = ts.split_day()
		zone = match ts.zone {
			"" => ""
			"UTC" | "Z" | "+00:00" => "Z"
			other => "Z[${other}]"
		}
		"${Date32.days_to_str(days)}T${ts.unit.clock_str(time_of_day)}${zone}"
	}
}

expect Timestamp.from_raw(1_500, Timestamp(Millisecond, "")).map_ok(|t| t.to_unit(Second)) == Ok(Err(Inexact))
expect Timestamp.from_raw(-1, Timestamp(Second, "+00:00")).map_ok(|t| t.split_day()) == Ok({ days: -1, time_of_day: 86_399 })
expect Timestamp.from_raw(1, Int64).is_err()
expect Timestamp.from_raw(5, Timestamp(Nanosecond, "UTC")).map_ok(|t| t.data_type()) == Ok(Timestamp(Nanosecond, "UTC"))

text : I64, TimeUnit, Str -> Str
text = |since_epoch, unit, zone| Timestamp.{ since_epoch, unit, zone }.to_str()

expect text(0, Microsecond, "") == "1970-01-01T00:00:00" and text(2000, Microsecond, "") == "1970-01-01T00:00:00.002" and text(-1, Second, "") == "1969-12-31T23:59:59"
expect text(-86_400, Second, "") == "1969-12-31T00:00:00" and text(-86_401, Second, "") == "1969-12-30T23:59:59"
expect text(1_795_153_460_230, Millisecond, "UTC") == "2026-11-20T05:44:20.23Z" and text(0, Second, "+00:00") == "1970-01-01T00:00:00Z" and text(0, Second, "Europe/Paris") == "1970-01-01T00:00:00Z[Europe/Paris]"

# No count overflows, the lowest and the highest included.
expect text(I64.lowest, Nanosecond, "") == "1677-09-21T00:12:43.145224192" and text(I64.highest, Nanosecond, "") == "2262-04-11T23:47:16.854775807"
expect text(I64.lowest, Second, "").ends_with("T08:29:52") and text(I64.highest, Second, "").ends_with("T15:30:07")
