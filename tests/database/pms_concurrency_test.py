"""Local-only PMS concurrency test. Requires psycopg[binary]."""
import os, sys, time, uuid, subprocess
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import psycopg
from psycopg.types.json import Jsonb

CONTAINER = 'supabase_db_project-management-system'
RUN = 'Concurrency automated ' + uuid.uuid4().hex
CODE = 'CF-CONCURRENCY-001'
PM1 = 'pm.test@example.com'
PM2 = 'pm2.test@example.com'

def check(condition, message):
    if not condition:
        raise AssertionError(message)

def passed(n, message):
    print(f'PASS {n:02d}: {message}', flush=True)

def scalar(c, sql, args=()):
    return c.execute(sql, args).fetchone()[0]

def actor(c, email):
    uid = scalar(c, 'select id from auth.users where email=%s', (email,))
    check(uid is not None, f'Missing user {email}')
    scalar(c, "select set_config('request.jwt.claim.sub',%s,false)", (str(uid),))
    scalar(c, "select set_config('request.jwt.claims',jsonb_build_object('sub',%s::text,'role','authenticated')::text,false)", (str(uid),))
    check(scalar(c, 'select auth.uid()') == uid, 'JWT identity mismatch')
    return uid

def token(c, p, d):
    return scalar(c, 'select private.get_custom_field_value_snapshot(%s,null,%s)', (p,d))

def mutate(c,p,d,value,t,reason):
    return scalar(c,'select public.upsert_custom_field_value(%s,null,%s,%s,%s,%s)',(p,d,Jsonb(value),t,reason))

def record(c,p,d):
    return c.execute('select field_value,updated_by from public.custom_field_values where project_id=%s and field_definition_id=%s and activity_id is null',(p,d)).fetchone()

def audit(c,p,reason):
    return c.execute("select performed_by,before_data->'field_value',after_data->'field_value' from public.audit_logs where project_id=%s and reason=%s and entity_type='custom_field'",(p,reason)).fetchall()

def expect_error(fn, code):
    try: fn()
    except psycopg.Error as e:
        check(e.sqlstate == code, f'Expected {code}, got {e.sqlstate}: {e}')
        return e
    raise AssertionError(f'Expected SQLSTATE {code}, but mutation succeeded')

def cleanup(c,p):
    # Resolve exact installed argument names, avoiding guesses about token order.
    args = c.execute("select proargnames from pg_proc where oid='public.delete_project(uuid,timestamptz,text,text)'::regprocedure").fetchone()[0]
    check(len(args)==4 and all(x and x.isidentifier() for x in args), 'Unexpected delete_project arguments')
    preview=scalar(c,'select public.preview_deletion(%s,null)',(p,))
    ts=scalar(c,'select updated_at from public.projects where id=%s',(p,))
    vals=[]
    for i,name in enumerate(args):
        if i==0: vals.append(p)
        elif i==1: vals.append(ts)
        elif 'token' in name:
            candidates=[v for k,v in preview.items() if 'token' in k and isinstance(v,str) and len(v)==64]
            check(len(candidates)==1, f'Cannot identify preview token: {list(preview)}')
            vals.append(candidates[0])
        elif 'reason' in name: vals.append(RUN+' cleanup')
        else: raise AssertionError(f'Unknown delete argument {name}')
    scalar(c,'select public.delete_project(%s,%s,%s,%s)',tuple(vals))
    check(scalar(c,'select is_deleted from public.projects where id=%s',(p,)), 'Soft deletion not verified')

def main():
    port_output=subprocess.check_output(['docker','port',CONTAINER,'5432/tcp'],text=True).strip()
    port=int(port_output.splitlines()[0].rsplit(':',1)[1])
    def connect(name):
        return psycopg.connect(host='127.0.0.1',port=port,dbname='postgres',user='postgres',password=os.environ.get('PMS_LOCAL_DB_PASSWORD','postgres'),application_name=name,autocommit=True,connect_timeout=5,options='-c statement_timeout=30000 -c idle_in_transaction_session_timeout=60000')
    with ExitStack() as stack:
        a,b,o=[stack.enter_context(connect('pms_auto_'+x)) for x in ('A','B','observer')]
        check(scalar(o,'select current_database()')=='postgres','Wrong database')
        passed(1,'Local Docker database connected')
        rows=o.execute("select p.id,d.id from public.projects p join public.custom_field_definitions d on d.project_id=p.id where p.project_code=%s and not p.is_deleted and d.field_key='concurrent_reference' and d.is_active",(CODE,)).fetchall()
        check(len(rows)==1,'Expected exactly one active fixture')
        p,d=rows[0]; initial=record(o,p,d)
        check(initial is not None,'Fixture value missing')
        passed(2,'Fixture verified; starting value '+repr(initial[0]))
        ap,bp,op=[scalar(c,'select pg_backend_pid()') for c in (a,b,o)]
        check(len({ap,bp,op})==3,'Sessions not independent'); passed(3,'Three distinct backend PIDs')
        u1,u2=actor(a,PM1),actor(b,PM2); actor(o,PM1)
        check(u1!=u2,'Actors identical'); passed(4,'Distinct authenticated PM identities')
        t=token(a,p,d); check(t==token(b,p,d),'Initial tokens differ'); passed(5,'Matching initial tokens')
        va=RUN+' A'; vb=RUN+' B'; ra=RUN+' A commit'; rb=RUN+' B stale'; rr=RUN+' B retry'
        second=None
        try:
            a.execute('begin isolation level read committed')
            r=mutate(a,p,d,va,t,ra)
            check(r['changed'] and not r['created'] and r['field_value']==va and r['updated_by']==str(u1),'A mutation mismatch')
            check(record(o,p,d)==initial,'Uncommitted value visible'); passed(6,'A mutation isolated and actor correct')
            b.execute('begin isolation level read committed')
            with ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(mutate,b,p,d,vb,t,rb)
                try:
                    deadline=time.monotonic()+8
                    while time.monotonic()<deadline:
                        waiting=scalar(o,"select exists(select 1 from pg_stat_activity s join pg_locks l on l.pid=s.pid where s.pid=%s and %s=any(pg_blocking_pids(s.pid)) and s.wait_event='advisory' and l.locktype='advisory' and not l.granted)",(bp,ap))
                        if waiting: break
                        if future.done(): raise AssertionError('B completed before A committed: '+repr(future.exception()))
                        time.sleep(.1)
                    else: raise AssertionError('Advisory contention not observed')
                    passed(7,'Observer confirmed B waiting on A advisory lock')
                    a.execute('commit'); passed(8,'A committed while B was waiting')
                    expect_error(lambda:future.result(timeout=35),'40001'); passed(9,'Waiting B rejected stale snapshot after A commit')
                finally:
                    if not future.done():
                        a.execute('rollback')
                        b.cancel()
            b.execute('rollback'); passed(10,'B rolled back')
            check(record(o,p,d)==(va,u1),'Committed value or actor mismatch'); passed(11,'A value and actor persisted')
            check(audit(o,p,ra)==[(u1,initial[0],va)] and not audit(o,p,rb),'A/stale audit mismatch'); passed(12,'Exactly one A audit, no stale audit')
            fresh=token(b,p,d); check(fresh!=t,'Token did not change'); passed(13,'Fresh token differs')
            b.execute('begin'); r=mutate(b,p,d,vb,fresh,rr)
            check(r['changed'] and r['field_value']==vb and r['updated_by']==str(u2),'Retry response mismatch'); b.execute('commit'); passed(14,'B retry committed')
            check(record(o,p,d)==(vb,u2) and audit(o,p,rr)==[(u2,va,vb)],'Retry persistence/audit mismatch'); passed(15,'B value, actor and audit verified')
            a.execute('begin'); mutate(a,p,d,RUN+' rollback',token(a,p,d),RUN+' rollback')
            check(not scalar(b,'select pg_try_advisory_xact_lock(hashtextextended(%s,0))',(str(p),)),'Lock unexpectedly available')
            a.execute('rollback')
            check(scalar(b,'select pg_try_advisory_xact_lock(hashtextextended(%s,0))',(str(p),)),'Lock not released')
            check(record(o,p,d)==(vb,u2) and not audit(o,p,RUN+' rollback'),'Rollback data/audit mismatch'); passed(16,'Rollback released lock and preserved data/audit')
            payload={'project':{'project_code':'CF-AUTO-'+uuid.uuid4().hex[:12],'name':'Automated concurrency independent fixture','planned_start_date':str(scalar(o,'select private.application_today()')),'planned_completion_date':str(scalar(o,'select private.application_today()+90'))},'custom_field_definitions':[{'field_key':'independent_reference','field_label':'Independent Reference','field_type':'text','field_scope':'project'}],'custom_fields':{'independent_reference':'Initial'}}
            second=scalar(o,'select public.create_project(%s)', (Jsonb(payload),))
            print('Independent fixture ID:',second,flush=True)
            d2=scalar(o,'select id from public.custom_field_definitions where project_id=%s and field_key=%s',(second,'independent_reference'))
            a.execute('begin'); scalar(a,'select private.lock_project_structure(%s)',(p,))
            # Observer is PM1, owner of second project; separate connection.
            o.execute('begin'); o.execute("set local lock_timeout='3s'")
            r=mutate(o,second,d2,'Independent update',token(o,second,d2),RUN+' independent')
            check(r['changed'] and r['field_value']=='Independent update','Independent mutation failed'); o.execute('commit'); a.execute('rollback')
            check(record(o,second,d2)==('Independent update',u1),'Independent mutation not persisted'); passed(17,'Different project mutation succeeded while first project locked')
            cleanup(o,second); cleanup(o,p); passed(18,'Both test fixtures soft-deleted through guarded RPC')
        finally:
            for c in (a,b,o):
                try: c.execute('rollback')
                except psycopg.Error: pass
            if second is not None: print('Independent fixture ID for recovery:',second,flush=True)
    print('ALL 18 TESTS PASSED',flush=True)

if __name__=='__main__':
    try: main()
    except Exception as e:
        print(f'FAIL: {type(e).__name__}: {e}',file=sys.stderr,flush=True)
        sys.exit(1)
