## The resolution of a time, timestamp or duration value.
TimeUnit := [Second, Millisecond, Microsecond, Nanosecond].{

	## Derived structural equality: `==` and `!=`.
	is_eq : _

	## How many of this unit make one second.
	per_second : TimeUnit -> I64
	per_second = |unit| match unit {
		Second => 1
		Millisecond => 1_000
		Microsecond => 1_000_000
		Nanosecond => 1_000_000_000
	}

	## Convert a count of `from` units to `to` units. Exact or an error: a
	## coarser unit with a remainder is `Inexact`.
	convert : I64, TimeUnit, TimeUnit -> Try(I64, [Overflow, Inexact])
	convert = |value, from, to| {
		f = from.per_second()
		t = to.per_second()
		if t >= f {
			value.times_try(t // f).map_err(|_| Overflow)
		} else if value % (f // t) != 0 {
			Err(Inexact)
		} else {
			Ok(value // (f // t))
		}
	}

	## A count of `unit` since midnight as `HH:MM:SS`, then the fraction of the
	## second without its trailing zeros. A column may hold a count outside one
	## day: the hours then go past 23, and a count before midnight has a `-`.
	clock_str : TimeUnit, I64 -> Str
	clock_str = |unit, count| {
		sign = if (count < 0) "-" else ""
		seconds = (count // unit.per_second()).abs_diff(0)
		"${sign}${pad(seconds // 3600)}:${pad((seconds % 3600) // 60)}:${pad(seconds % 60)}${fraction(unit, count)}"
	}

	## A count of `unit` as seconds: `90`, `-0.5`.
	seconds_str : TimeUnit, I64 -> Str
	seconds_str = |unit, count| {
		sign = if (count < 0) "-" else ""
		"${sign}${(count // unit.per_second()).abs_diff(0).to_str()}${fraction(unit, count)}"
	}
}

pad : U64 -> Str
pad = |n| if (n < 10) "0${n.to_str()}" else n.to_str()

# The part of `count` below one second as `.5`, or "" when it is zero.
fraction : TimeUnit, I64 -> Str
fraction = |unit, count| {
	per = unit.per_second().to_u64_wrap()
	rest = (count % unit.per_second()).abs_diff(0)
	if rest == 0 {
		""
	} else {
		# One more digit in front keeps the leading zeros.
		".${trim_zeros((per + rest).to_str().drop_prefix("1"))}"
	}
}

trim_zeros : Str -> Str
trim_zeros = |text| if (text.ends_with("0")) trim_zeros(text.drop_suffix("0")) else text

expect TimeUnit.convert(3, Second, Millisecond) == Ok(3000)
expect TimeUnit.convert(1_500, Microsecond, Millisecond) == Err(Inexact)
expect TimeUnit.convert(2_000, Microsecond, Millisecond) == Ok(2)
expect TimeUnit.convert(I64.highest, Second, Nanosecond) == Err(Overflow)

expect TimeUnit.clock_str(Nanosecond, 0) == "00:00:00" and TimeUnit.clock_str(Nanosecond, 1_000_000) == "00:00:00.001" and TimeUnit.clock_str(Millisecond, 86_399_000) == "23:59:59" and TimeUnit.clock_str(Millisecond, 3_661_500) == "01:01:01.5"
expect TimeUnit.clock_str(Second, 86_400) == "24:00:00" and TimeUnit.clock_str(Millisecond, -1) == "-00:00:00.001"
expect TimeUnit.clock_str(Second, I64.lowest) == "-2562047788015215:30:08" and TimeUnit.clock_str(Nanosecond, I64.lowest) == "-2562047:47:16.854775808"
expect TimeUnit.seconds_str(Second, 90) == "90" and TimeUnit.seconds_str(Millisecond, -500) == "-0.5" and TimeUnit.seconds_str(Nanosecond, I64.lowest) == "-9223372036.854775808"
