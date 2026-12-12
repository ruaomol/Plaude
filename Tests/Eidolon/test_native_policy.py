import ast
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

from reach_out_policy import assess, due_at, _at_night, _morning_after
from policy_worker import serve


def at(day, hour, minute=0, zone="Asia/Shanghai"):
    return datetime(2026, 10, day, hour, minute, tzinfo=ZoneInfo(zone)).timestamp()


def request(**fields):
    return dict(enabled=True, now=at(22, 15), contact=at(22, 9), tier="intimate", place=0.5,
                morning=0.5, zone="Asia/Shanghai", reached=0, todayCount=0, perDay=3,
                started=at(22, 8), busy=False, **fields)


def test_timing_helpers_match_upstream_across_timezones_and_dst():
    source=Path(__file__).resolve().parent/"Fixtures/reach_outs.py"
    import hashlib, json
    manifest=json.loads((Path(__file__).resolve().parents[2]/"Resources/Companion/Eidolon/UPSTREAM.json").read_text())
    assert hashlib.sha256(source.read_bytes()).hexdigest()==manifest['sourceFiles']['backend/src/eidolon/reach_outs.py']
    tree=ast.parse(source.read_text())
    # Execute only upstream's pure helpers, without its server dependencies.
    helpers=[n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name in {"_at_night","_morning_after"}]
    scope=dict(datetime=datetime,time=__import__('datetime').time,timedelta=timedelta,ZoneInfo=ZoneInfo,
               NIGHT=(__import__('datetime').time(22),__import__('datetime').time(8)))
    exec(compile(ast.Module(body=helpers,type_ignores=[]),str(source),'exec'),scope)
    for zone in ["Asia/Shanghai","Asia/Tokyo","America/New_York","Europe/London"]:
        tz=ZoneInfo(zone)
        for i in range(24*14):
            d=datetime(2026,10,25,tzinfo=timezone.utc)+timedelta(hours=i)
            assert _at_night(d,tz)==scope['_at_night'](d,tz)
            assert _morning_after(d,tz)==scope['_morning_after'](d,tz)


def test_unchanged_contact_does_not_redraw_due_time():
    a=request()
    first=assess(a)
    for seconds in range(60):
        assert assess({**a,"now":a['now']+seconds})['due']==first['due']
    assert first['ready']


def test_no_repeat_until_user_answers_and_no_busy_generation():
    a=request()
    for fields in [dict(reached=a['contact']),dict(busy=True),dict(enabled=False),dict(contact=at(10,9))]:
        assert not assess({**a,**fields})['ready']


def test_night_and_daily_cap_defer_to_same_sampled_morning():
    a={**request(),"now":at(22,23),"due":at(22,21)}
    assert assess(a)==dict(ready=False,due=at(23,9))
    b={**request(),"todayCount":3}
    assert assess(b)==dict(ready=False,due=at(23,9))


def test_missed_before_launch_is_not_delivered_as_backlog():
    a={**request(),"started":at(22,14)}
    result=assess(a)
    assert not result['ready'] and result['due']>a['now']


def test_original_interval_tiers():
    for tier,hours in [('intimate',(3,6)),('close',(8,16)),('trust',(20,36))]:
        # Compare away from quiet hours (night shift separately covered).
        contact=at(21,8)
        for place in [0,.123,.999]:
            expected=datetime.fromtimestamp(contact,ZoneInfo('Asia/Shanghai'))+timedelta(hours=hours[0]+(hours[1]-hours[0])*place)
            if _at_night(expected,ZoneInfo('Asia/Shanghai')):
                expected=_morning_after(expected,ZoneInfo('Asia/Shanghai'))+timedelta(hours=1)
            assert due_at(contact,tier,place,.5,'Asia/Shanghai')==expected.timestamp()


def test_worker_errors_are_bounded_and_call_can_reset():
    import json
    events=[dict(id=1,event='unknown'),dict(id=2,event='reset'),dict(id=3,event='turn_started',args=['你好']),dict(id=4,event='call_ending'),dict(id=5,event='user_said',args=['迟到的识别'])]
    output=[]
    serve([json.dumps(x) for x in events],output.append)
    assert output[0]['error']=='invalid_policy_event'
    assert output[2]['commands']==[dict(type='Reply',text='你好',voiced=True,number=1)]
    assert output[4]['commands']==[]


def test_application_observation_cannot_become_the_prefix_of_real_speech():
    import json
    for text in ['今天先聊到这，拜拜', '为什么喜欢看这个？', '他说拜拜是什么意思？']:
        for kind in ['user_said', 'user_typed']:
            events=[dict(event='reset'),dict(event='turn_started',args=['shared-screen narration','application'])]
            if kind=='user_said':
                events += [dict(event='user_started_talking'),dict(event='reply_dropped')]
            events += [dict(event=kind,args=[text]),dict(event='reply_dropped')]
            result=[]
            serve([json.dumps(dict(id=i,**event)) for i,event in enumerate(events)],result.append)
            replies=[command['text'] for row in result[2:] for command in row['commands'] if command['type']=='Reply']
            assert replies==[text]


def test_real_speech_follow_ons_still_join_and_empty_recognition_keeps_narration():
    from native_turns import NativeCallTurns
    taking=NativeCallTurns(text_only=True)
    taking.turn_started('screen narration','application')
    taking.user_started_talking();taking.reply_dropped()
    assert taking.user_said('')[0].text=='screen narration'
    assert taking.reply_dropped()==[]
    taking.user_said('我还有一句')
    assert taking.reply_dropped()[0].text=='我还有一句'
    taking.user_typed('再补充一句')
    assert taking.reply_dropped()[0].text=='我还有一句\n再补充一句'


def test_application_events_queue_separately_and_cannot_restart_an_ended_call():
    from native_turns import NativeCallTurns
    taking=NativeCallTurns(text_only=True)
    taking.turn_started('真实用户的话')
    queued=taking.application_event('screen narration')
    assert queued[0].text=='screen narration'
    taking.turn_started(queued[0].text,'application')
    taking.user_typed('新的用户原话')
    assert taking.reply_dropped()[0].text=='新的用户原话'
    taking.call_ending()
    assert taking.application_event('late screen narration')==[]
