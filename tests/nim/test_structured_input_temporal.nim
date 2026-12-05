import std/[options, unittest]
import leaf/temporal_protocol

suite "structured calendar and clock":
  test "strict Gregorian parsing and leap years":
    check parseDate("1900-02-29").isNone
    check parseDate("2000-02-29")==some(CivilDate(year:2000,month:2,day:29))
    check parseDate("2100-02-29").isNone
    for bad in ["0000-01-01","2024-02-30","2024-02-00","2024-2-03","2024/02/03","2024-02-003"]:
      check parseDate(bad).isNone

  test "days and months cross boundaries; month navigation clamps valid days":
    let d=CivilDate(year:2024,month:1,day:31)
    check d.moveMonth(1)==CivilDate(year:2024,month:2,day:29)
    check d.addDays(-31)==CivilDate(year:2023,month:12,day:31)
    check d.addDays(1)==CivilDate(year:2024,month:2,day:1)
    check weekday(CivilDate(year:2024,month:1,day:1))==0
    check weekday(d)==2

  test "inclusive bounds retain endpoints and navigation skips blocked days":
    let minDate=parseDate("2000-02-28").get
    let maxDate=parseDate("2000-03-01").get
    let blocked=parseDate("2000-02-29").get
    let limits=DateLimits(minimum:some(minDate),maximum:some(maxDate),disabled: @[blocked])
    check limits.legal
    check limits.allows(minDate) and limits.allows(maxDate)
    check not limits.allows(blocked)
    check limits.navigableDay(blocked,1)==some(maxDate)
    check limits.navigableDay(blocked,-1)==some(minDate)
    check not DateLimits(minimum:some(maxDate),maximum:some(minDate)).legal

  test "ASCII 24h minutes and optional seconds are exact":
    check parseClock("00:00")==some(0)
    check parseClock("23:59")==some(86340)
    check parseClock("23:59:59",true)==some(86399)
    for bad in ["24:00","12:60","9:00","12:00:00","12:00 PM","０９:００"]:
      check parseClock(bad).isNone
    check parseClock("23:59:60",true).isNone
