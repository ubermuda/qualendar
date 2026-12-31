"""Run with python3 test_http.py [path to qualendar]. Only uses a temporary database."""
import base64
import contextlib
import http.client
import os
import re
import secrets
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

binary = sys.argv[1] if len(sys.argv) > 1 else "zig-out/bin/qualendar"
password = secrets.token_hex(24)
auth = "Basic " + base64.b64encode(("owner:" + password).encode()).decode()
calendar = "/caldav/calendars/owner/home/"
path = calendar + "meeting.ics"
event = b"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:meeting\r\nDTSTART:20270101T140000Z\r\nSUMMARY:A & <B>\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
ns = "xmlns:d='DAV:' xmlns:c='urn:ietf:params:xml:ns:caldav'"
props = "<d:prop><d:getetag/><c:calendar-data/></d:prop>"


@contextlib.contextmanager
def server(db):
    env = dict(os.environ, QUALENDAR_PORT="0", QUALENDAR_PASSWORD=password, QUALENDAR_DB=db)
    with subprocess.Popen([binary], stderr=subprocess.PIPE, env=env) as child:
        try:
            line = child.stderr.readline()
            port = int(re.search(rb"127.0.0.1:(\d+)", line)[1])
            yield port
        finally:
            child.terminate()
            _, log = child.communicate(timeout=5)
            if log:
                print(log.decode(), file=sys.stderr)


def call(method, url, status, body=None, **headers):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        headers.setdefault("Authorization", auth)
        conn.request(method, url, body, headers)
        response = conn.getresponse()
        raw = response.read()
        assert response.status == status, (method, url, response.status, status, raw[:100])
        return response.headers, ET.fromstring(raw) if status == 207 else raw
    finally:
        conn.close()


def sync(token=""):
    xml = f"<d:sync-collection {ns}><d:sync-token>{token}</d:sync-token><d:sync-level>1</d:sync-level>{props}</d:sync-collection>"
    _, tree = call("REPORT", calendar, 207, xml)
    return tree.findtext("{DAV:}sync-token"), tree.findall("{DAV:}response")


with tempfile.TemporaryDirectory() as tmp:
    db = tmp + "/test.db"
    with server(db) as port:
        call("GET", path, 401, Authorization="Basic bad")
        call("OPTIONS", calendar, 200)
        call("GET", "/.well-known/caldav", 301)
        _, tree = call("PROPFIND", "/caldav/", 207, Depth="0")
        assert tree.findtext(".//{DAV:}current-user-principal/{DAV:}href") == "/caldav/principals/owner/"
        call("PROPFIND", calendar, 400, "<!DOCTYPE a><a/>")
        call("REPORT", calendar, 400, "<broken")
        initial, rows = sync()
        assert initial and not rows
        call("PUT", path, 400, b"bogus")
        h, _ = call("PUT", path, 201, event, **{"If-None-Match": "*"})
        tag = h["ETag"]
        assert call("GET", path, 200)[1] == event
        call("GET", path, 304, **{"If-None-Match": tag})
        call("PUT", path, 412, event, **{"If-None-Match": "*"})
        call("PUT", calendar + "other.ics", 409, event)
        first, rows = sync(initial)
        assert first != initial and len(rows) == 1
        assert rows[0].findtext(".//{urn:ietf:params:xml:ns:caldav}calendar-data").encode() == event
        multi = f"<c:calendar-multiget {ns}>{props}<d:href>{path}</d:href><d:href>{calendar}missing.ics</d:href></c:calendar-multiget>"
        _, tree = call("REPORT", calendar, 207, iter([multi[:50].encode(), multi[50:].encode()]))
        assert "404" in tree.findall("{DAV:}response")[1].findtext("{DAV:}status")
        query = f"<c:calendar-query {ns}>{props}<c:filter><c:comp-filter name='VCALENDAR'><c:comp-filter name='VEVENT'/></c:comp-filter></c:filter></c:calendar-query>"
        call("REPORT", calendar, 207, query)
        call("REPORT", calendar, 400, query.replace("name='VEVENT'/>", "name='VEVENT'><c:time-range/></c:comp-filter>"))
        changed = event.replace(b"A &", b"new &")
        h, _ = call("PUT", path, 204, changed, **{"If-Match": tag})
        second, rows = sync(first)
        assert second != first and len(rows) == 1
        call("PUT", path, 412, event, **{"If-Match": tag})
        call("DELETE", path, 412, **{"If-Match": tag})
        assert sync(second) == (second, [])
    with server(db) as port:
        assert call("GET", path, 200)[1] == changed
        call("DELETE", path, 204, **{"If-Match": h["ETag"]})
        call("GET", path, 404)
        last, rows = sync(second)
        assert last != second and "404" in rows[0].findtext("{DAV:}status")
        assert sync() == (last, [])
        assert sync(initial)[1]
print("DAV HTTP smoke tests passed")

# Apple-style property requests and calendar-query coverage on a fresh store.
with tempfile.TemporaryDirectory() as tmp, server(tmp + "/apple.db") as port:
    apple = "xmlns:cs='http://calendarserver.org/ns/' xmlns:a='http://apple.com/ns/ical/'"

    def find(url, properties, depth="0"):
        xml = f"<d:propfind {ns} {apple}><d:prop>{properties}</d:prop></d:propfind>"
        return call("PROPFIND", url, 207, xml, Depth=depth)[1]

    principal = find("/", "<d:current-user-principal/>").findtext(".//{DAV:}current-user-principal/{DAV:}href")
    assert find(principal, "<d:displayname/>").findtext(".//{DAV:}displayname") == "owner"
    home = find(principal, "<c:calendar-home-set/>").findtext(".//{urn:ietf:params:xml:ns:caldav}calendar-home-set/{DAV:}href")
    requested = ("<d:resourcetype/><d:displayname/><d:current-user-privilege-set/>"
                 "<d:supported-report-set/><cs:getctag/><a:calendar-color/><a:calendar-order/>"
                 "<d:sync-token/><c:supported-calendar-component-set/><c:schedule-inbox-URL/>")
    collection = find(home.rstrip("/"), requested, "1").findall("{DAV:}response")[1]
    assert collection.findtext("{DAV:}href") == calendar
    assert collection.find(".//{DAV:}report/{DAV:}sync-collection") is not None
    assert collection.findtext(".//{http://apple.com/ns/ical/}calendar-color").startswith("#")
    assert "404" in collection.findall("{DAV:}propstat")[-1].findtext("{DAV:}status")
    call("PROPFIND", path, 404, Depth="0")
    before = collection.findtext(".//{http://calendarserver.org/ns/}getctag")
    recurring = """BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Qualendar//EN
BEGIN:VEVENT
UID:series
DTSTAMP:20260301T120000Z
DTSTART;TZID=Europe/Paris:20260322T100000
DTEND;TZID=Europe/Paris:20260322T110000
RRULE:FREQ=WEEKLY;COUNT=5
EXDATE;TZID=Europe/Paris:20260405T100000
SUMMARY:Weekly
END:VEVENT
BEGIN:VEVENT
UID:series
DTSTAMP:20260301T120000Z
RECURRENCE-ID;TZID=Europe/Paris:20260412T100000
DTSTART;TZID=Europe/Paris:20260413T100000
DTEND;TZID=Europe/Paris:20260413T110000
SUMMARY:Moved
END:VEVENT
END:VCALENDAR
""".replace("\n", "\r\n").encode()
    tags, _ = call("PUT", path, 201, recurring)
    obj = find(path, "<d:getetag/><d:getcontentlength/>")
    assert obj.findtext(".//{DAV:}getetag") == tags["ETag"]
    assert int(obj.findtext(".//{DAV:}getcontentlength")) == len(recurring)
    call("PUT", calendar + "day.ics", 201, event.replace(b"DTSTART:20270101T140000Z", b"DTSTART;VALUE=DATE:20270101"))
    assert find(calendar, "<cs:getctag/>").findtext(".//{http://calendarserver.org/ns/}getctag") != before

    def matches(start, end, expected):
        window = f"<c:time-range start='{start}' end='{end}'/>"
        xml = query.replace("name='VEVENT'/>", f"name='VEVENT'>{window}</c:comp-filter>")
        _, tree = call("REPORT", calendar, 207, xml)
        found = [n.text for n in tree.findall(".//{DAV:}href")]
        assert found == expected, (start, end, found, expected)

    matches("20260322T090000Z", "20260322T100000Z", [path])
    matches("20260329T080000Z", "20260329T090000Z", [path])
    matches("20260329T090000Z", "20260329T100000Z", [])
    matches("20260405T080000Z", "20260405T090000Z", [])
    matches("20260412T080000Z", "20260412T090000Z", [])
    matches("20260413T080000Z", "20260413T090000Z", [path])
    matches("20270101T230000Z", "20270102T000000Z", [calendar + "day.ics"])
    matches("20270102T000000Z", "20270103T000000Z", [])
    page = f"<d:sync-collection {ns}><d:sync-token/><d:sync-level>1</d:sync-level><d:limit><d:nresults>1</d:nresults></d:limit>{props}</d:sync-collection>"
    _, partial = call("REPORT", calendar, 207, page)
    assert "507" in partial.findall("{DAV:}response")[-1].findtext("{DAV:}status")
    _, remaining = sync(partial.findtext("{DAV:}sync-token"))
    assert len(remaining) == 1 and remaining[0].findtext("{DAV:}href") == calendar + "day.ics"
    patch = """<d:propertyupdate xmlns:d="DAV:" xmlns:a="http://apple.com/ns/ical/"><d:set><d:prop>
    <d:displayname>Home &amp; friends</d:displayname><a:calendar-color>#ABCDEFff</a:calendar-color>
    </d:prop></d:set></d:propertyupdate>"""
    _, reply=call("PROPPATCH",calendar,207,patch)
    assert all("200" in n.text for n in reply.iter("{DAV:}status"))
    _, reply=call("PROPPATCH",calendar,207,patch.replace("Home","Other").replace("</d:prop>","<d:getetag/></d:prop>"))
    assert [n.text.split()[1] for n in reply.iter("{DAV:}status")]==["424","424","403"]
    info=find(calendar,"<d:displayname/><a:calendar-color xmlns:a='http://apple.com/ns/ical/'/>")
    assert info.findtext(".//{DAV:}displayname")=="Home & friends"
    assert info.findtext(".//{http://apple.com/ns/ical/}calendar-color")=="#ABCDEFFF"
    periods = event.replace(b"UID:meeting", b"UID:periods").replace(b"SUMMARY:", b"RDATE;VALUE=PERIOD:20280101T080000Z/20280101T110000Z,20280102T080000Z/PT3H\r\nSUMMARY:")
    call("PUT",calendar+"period.ics",201,periods)
    for day in ("20280101","20280102"):
        matches(day+"T103000Z",day+"T110000Z",[calendar+"period.ics"])
        matches(day+"T110000Z",day+"T120000Z",[])
    changed=recurring.replace(b"COUNT=5",b"COUNT=6").replace(b"RECURRENCE-ID;",b"RECURRENCE-ID;RANGE=THISANDFUTURE;").replace(b"20260413T110000",b"20260413T120000")
    call("PUT",path,204,changed)
    matches("20260419T080000Z","20260419T090000Z",[])
    matches("20260420T093000Z","20260420T100000Z",[path])
    matches("20260420T100000Z","20260420T110000Z",[])
print("Discovery, pagination, recurrence and date ranges passed")

# A report timezone must not leak into subsequent queries or override UTC.
with tempfile.TemporaryDirectory() as tmp, server(tmp + "/timezone.db") as port:
    zone = """<c:timezone>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTIMEZONE
TZID:Custom/Household
BEGIN:STANDARD
DTSTART:19700101T000000
TZOFFSETFROM:+0230
TZOFFSETTO:+0230
END:STANDARD
END:VTIMEZONE
END:VCALENDAR
</c:timezone>"""

    def timed(start, end, tz="", status=207):
        window = f"<c:time-range start='{start}' end='{end}'/>"
        xml = query.replace("name='VEVENT'/>", f"name='VEVENT'>{window}</c:comp-filter>")
        xml = xml.replace("</c:calendar-query>", tz + "</c:calendar-query>")
        _, result = call("REPORT", calendar, status, xml)
        if status != 207:
            return result
        return [n.text.removeprefix(calendar) for n in result.findall(".//{DAV:}href")]

    call("PUT", path, 201, event)
    floating=event.replace(b"meeting",b"floating").replace(b"T140000Z",b"T140000\r\nRRULE:FREQ=DAILY;COUNT=2")
    call("PUT", calendar+"local.ics", 201, floating)
    day=event.replace(b"meeting",b"day").replace(b"DTSTART:20270101T140000Z",b"DTSTART;VALUE=DATE:20270103")
    call("PUT",calendar+"day.ics",201,day)
    assert timed("20270101T113000Z","20270101T120000Z",zone)==["local.ics"]
    assert timed("20270102T113000Z","20270102T120000Z",zone)==["local.ics"]
    assert timed("20270101T140000Z","20270101T143000Z",zone)==["meeting.ics"]
    assert timed("20270101T140000Z","20270101T143000Z")==["meeting.ics","local.ics"]
    assert timed("20270102T213000Z","20270102T220000Z",zone)==["day.ics"]
    assert timed("20270103T213000Z","20270103T220000Z",zone)==[]
    timed("20270101T140000Z","20270101T143000Z","<c:timezone>invalid</c:timezone>",400)
    dense=event.replace(b"meeting",b"dense").replace(b"SUMMARY:",b"RRULE:FREQ=SECONDLY;COUNT=150000\r\nSUMMARY:")
    call("PUT",calendar+"dense.ics",201,dense)
    failed=timed("20270103T000000Z","20270103T010000Z",status=403)
    assert ET.fromstring(failed).find("{DAV:}number-of-matches-within-limits") is not None
    assert call("GET",path,200)[1]==event
print("Floating report timezone and bounded recurrence failure passed")

with tempfile.TemporaryDirectory() as tmp, server(tmp + "/filters.db") as port:
    attendees = (b"ATTENDEE;PARTSTAT=ACCEPTED:mailto:alex@example.org\r\n"
                 b"ATTENDEE;PARTSTAT=DECLINED:mailto:lee@example.org\r\n")
    call("PUT",path,201,event.replace(b"SUMMARY:",attendees+b"SUMMARY:"))
    call("PUT",calendar+"series.ics",201,changed)
    def select_filters(filters, expected, status=207):
        xml=query.replace("name='VEVENT'/>", f"name='VEVENT'>{filters}</c:comp-filter>")
        _,tree=call("REPORT",calendar,status,xml)
        if status==207:
            assert [x.text[len(calendar):] for x in tree.findall(".//{DAV:}href")]==expected,filters
        else:
            assert ET.fromstring(tree).find("{urn:ietf:params:xml:ns:caldav}"+expected) is not None

    select_filters("<c:prop-filter name='attendee'/>",["meeting.ics"])
    select_filters("<c:prop-filter name='ATTENDEE'><c:is-not-defined/></c:prop-filter>",["series.ics"])
    attendee=("<c:prop-filter name='ATTENDEE'><c:text-match>ALEX</c:text-match>"
              "<c:param-filter name='PARTSTAT'><c:text-match>accepted</c:text-match></c:param-filter></c:prop-filter>")
    select_filters(attendee,["meeting.ics"])
    select_filters(attendee.replace("accepted","declined"),[])
    select_filters(attendee.replace("ALEX","lee").replace("accepted","declined"),["meeting.ics"])
    select_filters(attendee.replace("PARTSTAT","ROLE").replace("<c:text-match>accepted</c:text-match>","<c:is-not-defined/>"),["meeting.ics"])
    select_filters(attendee.replace("<c:text-match>ALEX","<c:text-match collation='i;octet'>ALEX"),[])
    select_filters(attendee.replace("<c:text-match>ALEX","<c:text-match collation='unsupported'>ALEX"),"supported-collation",403)
    select_filters("<c:prop-filter name='UID'><c:text-match negate-condition='yes'>meeting</c:text-match></c:prop-filter>",["series.ics"])
    week="<c:time-range start='20260420T090000Z' end='20260420T100000Z'/>"
    summary="<c:prop-filter name='SUMMARY'><c:text-match>moved</c:text-match></c:prop-filter>"
    select_filters(week+summary,["series.ics"])
    select_filters(week+summary.replace("moved","weekly"),[])
    select_filters(week.replace("20260420","20260322")+summary,[])
    select_filters(week.replace("20260420","20260322")+summary.replace("moved","weekly"),["series.ics"])
    select_filters(summary+attendee,[])
print("Calendar property, parameter, collation and occurrence filters passed")

with tempfile.TemporaryDirectory() as tmp, server(tmp + "/expand.db") as port:
    tag=call("PUT",path,201,changed)[0]["ETag"]
    def report_data(options, report=multi, status=207):
        xml=report.replace("<c:calendar-data/>",f"<c:calendar-data>{options}</c:calendar-data>")
        _,tree=call("REPORT",calendar,status,xml)
        if status!=207:
            return tree
        return tree.findtext(".//{urn:ietf:params:xml:ns:caldav}calendar-data")

    expand="<c:expand start='20260322T090000Z' end='20260427T080000Z'/>"
    expanded=report_data(expand)
    assert expanded.count("BEGIN:VEVENT")==4,expanded
    assert expanded.count("RECURRENCE-ID:")==3,expanded
    assert expanded.count("SUMMARY:Moved")==2
    assert "DTSTART:20260322T090000Z" in expanded
    assert "DTSTART:20260329T080000Z" in expanded
    assert "RECURRENCE-ID:20260419T080000Z" in expanded
    assert "DTSTART:20260420T080000Z" in expanded
    assert "DTEND:20260420T100000Z" in expanded
    assert all(k not in expanded for k in ("VTIMEZONE","TZID","RDATE","RRULE","EXDATE","RANGE="))
    assert report_data(expand,query)==expanded
    fields=("<c:comp name='VCALENDAR'><c:prop name='VERSION'/><c:comp name='VEVENT'>"
            "<c:prop name='UID'/><c:prop name='SUMMARY' novalue='yes'/></c:comp></c:comp>")
    def limited(start, end):
        return f"<c:limit-recurrence-set start='{start}Z' end='{end}Z'/>"

    early = limited("20260322T090000", "20260412T080000")
    original = limited("20260412T083000", "20260412T090000")
    shifted = limited("20260420T093000", "20260420T100000")
    freebusy = early.replace("limit-recurrence-set", "limit-freebusy-set")
    master = report_data(early)
    assert "RRULE:" in master and "EXDATE" in master and "Moved" not in master
    assert report_data(freebusy) == changed.decode()
    assert report_data(early+freebusy,query) == master
    assert report_data(expand+freebusy) == expanded
    assert "SUMMARY:Moved" in report_data(original)
    assert "RANGE=THISANDFUTURE" in report_data(shifted,query)
    assert "Moved" in report_data(limited("20260419T080000","20260419T090000"))
    assert "Moved" not in report_data(limited("20260420T100000","20260420T110000"))
    assert report_data(fields+early).count("UID:series")==1
    for bad in (expand+early,early+early,freebusy+early,freebusy+freebusy,
                "<c:limit-recurrence-set/>",limited("20260412T080000","20260412T080000"),
                freebusy.replace("20260322","20260230")):
        report_data(bad,status=400)
    partial=report_data(fields+expand,query)
    assert partial.count("UID:series")==4 and partial.count("SUMMARY:\r\n")==4
    assert "DTSTART" not in partial and "PRODID" not in partial and "VERSION:2.0" in partial
    assert "BEGIN:VEVENT" not in report_data(expand.replace("20260322T090000Z","20260420T100000Z"))
    report_data("<c:expand start='20260322T090000Z'/>",status=400)
    report_data(fields.replace("yes","bogus"),status=400)
    report_data(fields.replace("VCALENDAR","VEVENT"),status=400)
    h,saved=call("GET",path,200)
    assert saved==changed and h["ETag"]==tag
    folded=event.replace(b"UID:meeting",b"UID:series").replace(b"SUMMARY:A & <B>",b'SUMMARY:private\r\n continuation\r\nATTENDEE;CN="a:b":mailto:user@example.org\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\nEND:VALARM')
    call("PUT",path,204,folded)
    selected=report_data(fields.replace("SUMMARY","ATTENDEE"))
    assert 'ATTENDEE;CN="a:b":\r\n' in selected and "mailto" not in selected
    assert "continuation" not in selected and "VALARM" not in selected
    assert "continuation" not in report_data(fields)
    assert "VALARM" in report_data("<c:comp name='VCALENDAR'><c:allcomp/></c:comp>")
    dense=folded.replace(b"SUMMARY:",b"RRULE:FREQ=SECONDLY\r\nSUMMARY:")
    call("PUT",path,204,dense)
    denied=report_data("<c:expand start='20270101T140000Z' end='20270101T160000Z'/>",status=403)
    assert ET.fromstring(denied).find("{DAV:}number-of-matches-within-limits") is not None
    assert call("GET",path,200)[1]==dense
    large=event.replace(b"meeting",b"series").replace(b"SUMMARY:",b"RRULE:FREQ=DAILY;COUNT=20\r\nDESCRIPTION:large\r\n"+(b" "+b"x"*70+b"\r\n")*1700+b"SUMMARY:")
    call("PUT",path,204,large)
    report_data("<c:expand start='20270101T000000Z' end='20270201T000000Z'/>",status=403)
    assert report_data("<c:expand start='20270101T000000Z' end='20270102T000000Z'/>").count("BEGIN:VEVENT")==1
    day=event.replace(b"meeting",b"series").replace(b"DTSTART:20270101T140000Z",b"DTSTART;VALUE=DATE:20270101\r\nRRULE:FREQ=DAILY;COUNT=2")
    call("PUT",path,204,day)
    all_day=report_data("<c:expand start='20270102T000000Z' end='20270103T000000Z'/>")
    assert "DTSTART;VALUE=DATE:20270102" in all_day and "RECURRENCE-ID;VALUE=DATE:20270102" in all_day,all_day
    cancelled=changed.replace(b"SUMMARY:Moved",b"SUMMARY:Moved\r\nSTATUS:CANCELLED")
    call("PUT",path,204,cancelled)
    assert report_data(expand).count("BEGIN:VEVENT")==2
    assert "STATUS:CANCELLED" in report_data(shifted)
    call("PUT",path,204,recurring)
    assert "Moved" in report_data(original)
    assert "Moved" in report_data(limited("20260413T080000","20260413T090000"))
    assert "Moved" not in report_data(shifted)
    call("PUT",path,400,recurring.replace(b"END:VCALENDAR",b"BEGIN:VFREEBUSY\r\nEND:VFREEBUSY\r\nEND:VCALENDAR"))
    call("PUT",path,204,periods.replace(b"UID:periods",b"UID:series"))
    spans=report_data("<c:expand start='20280101T093000Z' end='20280103T000000Z'/>")
    assert "DTEND:20280101T110000Z" in spans and "DTEND:20280102T110000Z" in spans,spans
    # Cancellation without DTSTART uses the original explicit RDATE period.
    detached = (b"BEGIN:VEVENT\r\nUID:series\r\nRECURRENCE-ID:20280101T080000Z\r\n"
                b"STATUS:CANCELLED\r\nEND:VEVENT\r\n")
    first = periods.replace(b"UID:periods",b"UID:series").replace(b"BEGIN:VEVENT",detached+b"BEGIN:VEVENT")
    call("PUT",path,204,first)
    assert "STATUS:CANCELLED" in report_data(limited("20280101T103000","20280101T110000"))
    assert "STATUS:CANCELLED" not in report_data(limited("20280101T110000","20280101T120000"))
    # Preserve the master and timezone-independent DATE values at midnight.
    day_override = (b"BEGIN:VEVENT\r\nUID:series\r\nRECURRENCE-ID;VALUE=DATE:20270102\r\n"
                    b"DTSTART;VALUE=DATE:20270104\r\nSUMMARY:Rescheduled\r\nEND:VEVENT\r\n")
    call("PUT",path,204,day.replace(b"END:VCALENDAR",day_override+b"END:VCALENDAR"))
    for date in ("20270102","20270104"):
        assert "Rescheduled" in report_data(limited(date+"T220000",date+"T230000"))
    assert "Rescheduled" not in report_data(limited("20270103T000000","20270104T000000"))
print("Expansion, recurrence limits, property projections and resource limits passed")

with tempfile.TemporaryDirectory() as tmp, server(tmp + "/alarms.db") as port:
    alarms = b"""DTSTAMP:20261201T100000Z
DURATION:PT1H
RRULE:FREQ=DAILY;COUNT=3
EXDATE:20270103T140000Z
BEGIN:VALARM
TRIGGER:-PT15M
REPEAT:2
DURATION:PT5M
ACTION:DISPLAY
DESCRIPTION:Reminder
END:VALARM
BEGIN:VALARM
TRIGGER;RELATED=END:PT10M
ACTION:AUDIO
END:VALARM
""".replace(b"\n",b"\r\n")
    call("PUT",path,201,event.replace(b"END:VEVENT",alarms+b"END:VEVENT"))
    call("PUT",calendar+"other.ics",201,event.replace(b"meeting",b"other"))

    def minute(day,hhmm):
        return f"<c:time-range start='{day}T{hhmm}00Z' end='{day}T{hhmm}59Z'/>"
    def alarm_filter(window="", action=None):
        if action:
            window+=f"<c:prop-filter name='ACTION'><c:text-match>{action}</c:text-match></c:prop-filter>"
        return f"<c:comp-filter name='VALARM'>{window}</c:comp-filter>"
    def property_time(name,window):
        return f"<c:prop-filter name='{name}'>{window}</c:prop-filter>"

    select_filters(alarm_filter(),["meeting.ics"])
    select_filters(alarm_filter("<c:is-not-defined/>"),["other.ics"])
    select_filters(alarm_filter(minute("20270102","1345"),"display"),["meeting.ics"])
    select_filters(alarm_filter(minute("20270102","1355")),["meeting.ics"])
    select_filters(alarm_filter(minute("20270102","1356")),[])
    select_filters(alarm_filter(minute("20270103","1355")),[])
    select_filters(alarm_filter(minute("20270102","1510"),"audio"),["meeting.ics"])
    select_filters(alarm_filter(minute("20270102","1510"),"display"),[])
    select_filters(property_time("DTSTAMP",minute("20261201","1000")),["meeting.ics"])
    select_filters(property_time("DTSTAMP",minute("20261201","1001")),[])
    select_filters(property_time("DTSTART",minute("20270102","1400")),["meeting.ics"])
    select_filters(property_time("DTEND",minute("20270102","1500")),["meeting.ics"])
    select_filters(property_time("DTEND",minute("20270102","1501")),[])
    select_filters(minute("20270101","1400")+alarm_filter(minute("20270102","1345")),[])
    absolute=alarms.replace(b"TRIGGER:-PT15M",b"TRIGGER;VALUE=DATE-TIME:20261231T090000Z")
    call("PUT",path,204,event.replace(b"END:VEVENT",absolute+b"END:VEVENT"))
    select_filters(alarm_filter(minute("20261231","0910")),["meeting.ics"])
    select_filters(alarm_filter(minute("20261231","0915")),[])
print("Nested VALARM and property time-range filters passed")

# Some CalDAV clients percent-encode filenames returned by discovery.
with tempfile.TemporaryDirectory() as tmp, server(tmp + "/encoded.db") as port:
    plain = calendar + "event@example.org.ics"
    encoded = plain.replace("@", "%40")
    call("PUT", plain, 201, event)
    assert call("GET", encoded, 200)[1] == event
    batch = f"<c:calendar-multiget {ns}>{props}<d:href>{encoded}</d:href></c:calendar-multiget>"
    _, tree = call("REPORT", calendar, 207, batch)
    assert tree.findtext(".//{DAV:}href") == plain
    assert tree.findtext(".//{urn:ietf:params:xml:ns:caldav}calendar-data").encode() == event
    for invalid in ("%2F", "%2540", "%00", "%ZZ"):
        call("GET", encoded.replace("%40", invalid), 404)
        call("REPORT", calendar, 400, batch.replace("%40", invalid))
