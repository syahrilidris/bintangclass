-- Bintang Class: Row Level Security test suite.
--
-- Signs in as every kind of user across two centres and checks what each can see and change.
-- Everything runs inside one DO block that always ends by raising, so the whole run is rolled back
-- and leaves no test data behind. Read the result from the error message:
--   "RLS TESTS PASSED: 41/41"  or  "RLS TESTS FAILED: 3/41 ..." followed by the failing checks.
--
-- Run:  psql "$DATABASE_URL" -f supabase/tests/rls_test.sql 2>&1 | grep -q "RLS TESTS PASSED"

do $test$
declare
  o1 uuid := gen_random_uuid();  -- owner, centre A
  a1 uuid := gen_random_uuid();  -- admin, centre A
  t1 uuid := gen_random_uuid();  -- teacher, centre A
  p1 uuid := gen_random_uuid();  -- parent of s1, centre A
  p2 uuid := gen_random_uuid();  -- parent at A, not yet linked to any child
  x  uuid := gen_random_uuid();  -- signed in, belongs nowhere
  o2 uuid := gen_random_uuid();  -- owner, centre B
  pa uuid := gen_random_uuid();  -- platform admin
  ca uuid; cb uuid;               -- centres
  c1 uuid; c2 uuid; cb1 uuid;     -- classes (t1 teaches c1; c2 has no teacher)
  s1 uuid; s2 uuid; s3 uuid; sb uuid;  -- students (s1, s2 in c1; s3 in c2)
  inv_token text;
  hw uuid;
  bcode text; btoken text; bfeed jsonb;
  ccode text; who jsonb;
  cverifier text := 'test-verifier-0123456789-0123456789-0123456789';
  cchallenge text := rtrim(translate(encode(extensions.digest('test-verifier-0123456789-0123456789-0123456789', 'sha256'), 'base64'), '+/', '-_'), '=');
  capp text := 'https://app.bintangkids.com/auth/bintang';
  n int;
  total int := 0;
  failed text[] := '{}';
begin
  -- helpers (temporary, rolled back with everything else)
  create function pg_temp.sign_in(u uuid) returns void language plpgsql as $f$
  begin
    perform set_config('role', 'postgres', true);
    if u is null then
      perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
      perform set_config('role', 'anon', true);
    else
      perform set_config('request.jwt.claims', json_build_object('sub', u::text, 'role', 'authenticated')::text, true);
      perform set_config('role', 'authenticated', true);
    end if;
  end $f$;
  create function pg_temp.sign_out() returns void language plpgsql as $f$
  begin
    perform set_config('role', 'postgres', true);
    perform set_config('request.jwt.claims', '', true);
  end $f$;
  -- rows affected, or -1 if the statement raised
  create function pg_temp.run(stmt text) returns int language plpgsql as $f$
  declare n int;
  begin
    execute stmt; get diagnostics n = row_count; return n;
  exception when others then return -1;
  end $f$;
  create function pg_temp.cnt(q text) returns int language plpgsql as $f$
  declare n int;
  begin
    execute 'select count(*) from (' || q || ') q' into n; return n;
  exception when others then return -1;
  end $f$;
  grant execute on all functions in schema pg_temp to anon, authenticated;

  -- users
  insert into auth.users (id, instance_id, aud, role, email)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', e
  from (values (o1, 'o1@test.bintang'), (a1, 'a1@test.bintang'), (t1, 't1@test.bintang'), (p1, 'p1@test.bintang'),
               (p2, 'p2@test.bintang'), (x, 'x@test.bintang'), (o2, 'o2@test.bintang'), (pa, 'pa@test.bintang')) v (u, e);
  insert into public.platform_admins (user_id) values (pa);

  -- ===== setup through the real API paths =====
  perform pg_temp.sign_in(o1);
  ca := public.create_centre('Test Centre A', 'test-a-' || substr(md5(random()::text), 1, 8), '0123456789', 'Shah Alam', 'Ustaz O');
  insert into public.memberships (centre_id, user_id, role) values (ca, a1, 'admin'), (ca, t1, 'teacher'), (ca, p1, 'parent'), (ca, p2, 'parent');
  insert into public.classes (centre_id, name, teacher_id) values (ca, 'Iqra Pagi', t1) returning id into c1;
  insert into public.students (centre_id, full_name, class_id) values (ca, 'Aisyah', c1) returning id into s1;
  insert into public.students (centre_id, full_name, class_id) values (ca, 'Umar', c1) returning id into s2;
  insert into public.classes (centre_id, name) values (ca, 'Tahfiz Petang') returning id into c2;
  insert into public.students (centre_id, full_name, class_id) values (ca, 'Ali', c2) returning id into s3;
  insert into public.guardians (centre_id, student_id, user_id) values (ca, s1, p1);

  perform pg_temp.sign_in(o2);
  cb := public.create_centre('Test Centre B', 'test-b-' || substr(md5(random()::text), 1, 8));
  insert into public.classes (centre_id, name) values (cb, 'Tahfiz') returning id into cb1;
  insert into public.students (centre_id, full_name, class_id) values (cb, 'Hafiz', cb1) returning id into sb;
  perform pg_temp.sign_out();

  -- ===== tenant isolation =====
  perform pg_temp.sign_in(null);
  total := total + 1; if pg_temp.cnt('select * from public.centres') > 0 then failed := array_append(failed, 'anon sees centres'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.students') > 0 then failed := array_append(failed, 'anon sees students'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.platform_daily_activity(30)') <> -1 then failed := array_append(failed, 'anon reads platform activity'::text); end if;

  perform pg_temp.sign_in(x);
  total := total + 1; if pg_temp.cnt('select * from public.centres') <> 0 then failed := array_append(failed, 'outsider sees centres'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.students') <> 0 then failed := array_append(failed, 'outsider sees students'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.platform_admins (user_id) values (%L)', x)) > 0 then failed := array_append(failed, 'outsider made self platform admin'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.memberships (centre_id, user_id, role) values (%L, %L, %L)', ca, x, 'parent')) > 0 then failed := array_append(failed, 'outsider joined centre without invite'::text); end if;

  perform pg_temp.sign_in(o2);
  total := total + 1; if pg_temp.cnt(format('select * from public.students where centre_id = %L', ca)) <> 0 then failed := array_append(failed, 'owner B sees students of A'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.students (centre_id, full_name) values (%L, %L)', ca, 'Intruder')) > 0 then failed := array_append(failed, 'owner B inserted student into A'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.students set full_name = %L where centre_id = %L', 'Hacked', ca)) > 0 then failed := array_append(failed, 'owner B updated students of A'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.students (centre_id, full_name, class_id) values (%L, %L, %L)', cb, 'Mixed', c1)) > 0 then failed := array_append(failed, 'student in B linked to class of A'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.activity_log where centre_id = %L', ca)) <> 0 then failed := array_append(failed, 'owner B reads activity log of A'::text); end if;

  -- ===== parents =====
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt('select * from public.students') <> 1 then failed := array_append(failed, 'parent does not see exactly own child'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.memberships') <> 1 then failed := array_append(failed, 'parent sees other members'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.invites') <> 0 then failed := array_append(failed, 'parent sees invites'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.students set page = 99 where id = %L', s1)) > 0 then failed := array_append(failed, 'parent edited own child record'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.attendance (centre_id, student_id, day, present, marked_by) values (%L, %L, current_date, true, %L)', ca, s1, p1)) > 0 then failed := array_append(failed, 'parent marked attendance'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.guardians (centre_id, student_id, user_id) values (%L, %L, %L)', ca, s2, p1)) > 0 then failed := array_append(failed, 'parent linked self to another child'::text); end if;

  -- recordings: recordings/<centre>/<student>/<file>
  total := total + 1; if pg_temp.run(format('insert into storage.objects (bucket_id, name, owner_id) values (%L, %L, %L)', 'recordings', ca || '/' || s1 || '/iqra-p5.webm', p1)) <> 1 then failed := array_append(failed, 'parent cannot upload own child''s recording'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into storage.objects (bucket_id, name, owner_id) values (%L, %L, %L)', 'recordings', ca || '/' || s2 || '/x.webm', p1)) > 0 then failed := array_append(failed, 'parent uploaded to another child''s folder'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into storage.objects (bucket_id, name, owner_id) values (%L, %L, %L)', 'recordings', cb || '/' || s1 || '/x.webm', p1)) > 0 then failed := array_append(failed, 'recording filed under another centre'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into storage.objects (bucket_id, name, owner_id) values (%L, %L, %L)', 'recordings', ca || '/x.webm', p1)) > 0 then failed := array_append(failed, 'recording accepted with malformed path'::text); end if;
  perform pg_temp.sign_in(p2);
  total := total + 1; if pg_temp.cnt('select * from public.students') <> 0 then failed := array_append(failed, 'unlinked parent sees students'::text); end if;

  -- ===== teachers =====
  perform pg_temp.sign_in(t1);
  total := total + 1; if pg_temp.cnt(format('select * from public.students where centre_id = %L', ca)) <> 2 then failed := array_append(failed, 'teacher does not see exactly own class'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.students where id = %L', s3)) <> 0 then failed := array_append(failed, 'teacher sees student outside own classes'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.attendance (centre_id, student_id, day, present, marked_by) values (%L, %L, current_date, true, %L)', ca, s3, t1)) > 0 then failed := array_append(failed, 'teacher marked attendance outside own classes'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from storage.objects where bucket_id = %L and name like %L', 'recordings', ca || '/' || s1 || '/%')) <> 1 then failed := array_append(failed, 'teacher cannot hear own student''s recording'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into storage.objects (bucket_id, name, owner_id) values (%L, %L, %L)', 'recordings', ca || '/' || s3 || '/x.webm', t1)) > 0 then failed := array_append(failed, 'teacher uploaded for student outside own classes'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.attendance (centre_id, class_id, student_id, day, present, marked_by) values (%L, %L, %L, current_date, true, %L)', ca, c1, s1, t1)) <> 1 then failed := array_append(failed, 'teacher cannot mark attendance'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.attendance (centre_id, student_id, day, present, marked_by) values (%L, %L, current_date, true, %L)', ca, s2, o1)) > 0 then failed := array_append(failed, 'teacher marked attendance in someone else''s name'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.progress (centre_id, student_id, book, page, by_user) values (%L, %L, %L, 5, %L)', ca, s1, 'Iqra 1', t1)) <> 1 then failed := array_append(failed, 'teacher cannot record progress'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.students (centre_id, full_name) values (%L, %L)', ca, 'New')) > 0 then failed := array_append(failed, 'teacher added student'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.attendance (centre_id, student_id, day, present, marked_by) values (%L, %L, current_date, true, %L)', cb, sb, t1)) > 0 then failed := array_append(failed, 'teacher marked attendance at other centre'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.invites') <> 0 then failed := array_append(failed, 'teacher sees invite tokens'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.activity_log') <> 0 then failed := array_append(failed, 'teacher reads activity log'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.platform_centre_stats()') <> -1 then failed := array_append(failed, 'teacher reads platform stats'::text); end if;

  -- ===== homework and recordings =====
  total := total + 1; if pg_temp.run(format('insert into public.homework (centre_id, class_id, title, created_by) values (%L, %L, %L, %L)', ca, c1, 'Iqra 4, pages 22-23', t1)) <> 1 then failed := array_append(failed, 'teacher cannot set homework for own class'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.homework (centre_id, class_id, title, created_by) values (%L, %L, %L, %L)', ca, c2, 'x', t1)) > 0 then failed := array_append(failed, 'teacher set homework for another class'::text); end if;
  perform pg_temp.sign_out();
  select id into hw from public.homework where class_id = c1 limit 1;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt('select * from public.homework') <> 1 then failed := array_append(failed, 'parent does not see child''s homework'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.submissions (centre_id, student_id, homework_id, audio_path, submitted_by) values (%L, %L, %L, %L, %L)', ca, s1, hw, ca || '/' || s1 || '/hw1.webm', p1)) <> 1 then failed := array_append(failed, 'parent cannot send child''s recording'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.submissions (centre_id, student_id, audio_path, submitted_by) values (%L, %L, %L, %L)', ca, s2, ca || '/' || s2 || '/hw2.webm', p1)) > 0 then failed := array_append(failed, 'parent sent recording for another child'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.submissions (centre_id, student_id, audio_path, submitted_by) values (%L, %L, %L, %L)', ca, s1, ca || '/' || s2 || '/hw3.webm', p1)) > 0 then failed := array_append(failed, 'submission points at another child''s audio'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.submissions (centre_id, student_id, audio_path, submitted_by, stars) values (%L, %L, %L, %L, 3)', ca, s1, ca || '/' || s1 || '/hw4.webm', p1)) > 0 then failed := array_append(failed, 'parent gave own recording stars'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.submissions set stars = 3 where student_id = %L', s1)) > 0 then failed := array_append(failed, 'parent edited teacher reply'::text); end if;
  perform pg_temp.sign_in(o2);
  total := total + 1; if pg_temp.cnt('select * from public.submissions') <> 0 then failed := array_append(failed, 'owner B sees recordings of A'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.homework') <> 0 then failed := array_append(failed, 'owner B sees homework of A'::text); end if;
  perform pg_temp.sign_in(t1);
  total := total + 1; if pg_temp.run(format('update public.submissions set stars = 3, verdict = %L, feedback = %L where student_id = %L', 'good', 'Bagus!', s1)) <> 1 then failed := array_append(failed, 'teacher cannot reply to recording'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.submissions set audio_path = %L where student_id = %L', ca || '/' || s1 || '/swap.webm', s1)) <> -1 then failed := array_append(failed, 'teacher changed recording audio'::text); end if;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt(format('select * from public.submissions where verdict = %L and reviewed_by = %L and reviewed_at is not null', 'good', t1)) <> 1 then failed := array_append(failed, 'parent cannot see teacher reply'::text); end if;
  total := total + 1; if pg_temp.run(format('delete from public.submissions where student_id = %L', s1)) > 0 then failed := array_append(failed, 'parent deleted a recording the teacher replied to'::text); end if;
  perform pg_temp.sign_in(t1);

  -- ===== notifications =====
  -- the teacher heard about the recording, the parent about the reply; nobody else sees either
  total := total + 1; if pg_temp.cnt(format('select * from public.notifications where kind = %L', 'recording')) < 1 then failed := array_append(failed, 'teacher not notified of recording'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.notifications where user_id <> auth.uid()') <> 0 then failed := array_append(failed, 'teacher sees others'' notifications'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.notifications (centre_id, user_id, kind, title, url) values (%L, %L, %L, %L, %L)', ca, p1, 'reply', 'Fake', '/x')) > 0 then failed := array_append(failed, 'user wrote a notification'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.notifications set title = %L', 'Changed')) > 0 then failed := array_append(failed, 'user changed notification text'::text); end if;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt(format('select * from public.notifications where kind = %L', 'reply')) < 1 then failed := array_append(failed, 'parent not notified of reply'::text); end if;
  total := total + 1; if pg_temp.run('update public.notifications set read_at = now()') < 1 then failed := array_append(failed, 'parent cannot mark notifications read'::text); end if;
  perform pg_temp.sign_in(p2);
  total := total + 1; if pg_temp.cnt('select * from public.notifications') <> 0 then failed := array_append(failed, 'other parent sees notifications'::text); end if;
  total := total + 1; if pg_temp.run(format('select public.push_gone(%L, array[%L])', 'guess', 'https://x')) <> -1 then failed := array_append(failed, 'push_gone accepted a wrong secret'::text); end if;
  perform pg_temp.sign_in(t1);

  -- ===== messages: only the child's parents, the class teacher, owner and admins =====
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.run(format('insert into public.messages (centre_id, student_id, body) values (%L, %L, %L)', ca, s1, 'Assalamualaikum ustaz')) <> 1 then failed := array_append(failed, 'parent cannot message about own child'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.messages (centre_id, student_id, body) values (%L, %L, %L)', ca, s2, 'Not my child')) > 0 then failed := array_append(failed, 'parent messaged about another child'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.messages (centre_id, student_id, sender_id, body) values (%L, %L, %L, %L)', ca, s1, t1, 'Pretending')) > 0 then failed := array_append(failed, 'parent sent as the teacher'::text); end if;
  perform pg_temp.sign_in(t1);
  total := total + 1; if pg_temp.cnt(format('select * from public.messages where student_id = %L', s1)) <> 1 then failed := array_append(failed, 'class teacher cannot read child''s messages'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.notifications where kind = %L', 'message')) < 1 then failed := array_append(failed, 'teacher not notified of message'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.messages (centre_id, student_id, body) values (%L, %L, %L)', ca, s1, 'Waalaikumsalam')) <> 1 then failed := array_append(failed, 'teacher cannot reply'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.messages set body = %L', 'Edited')) > 0 then failed := array_append(failed, 'message was edited'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.messages (centre_id, student_id, body) values (%L, %L, %L)', ca, s3, 'Other class')) > 0 then failed := array_append(failed, 'teacher messaged about a child in another class'::text); end if;
  perform pg_temp.sign_in(p2);
  total := total + 1; if pg_temp.cnt('select * from public.messages') <> 0 then failed := array_append(failed, 'other parent reads messages'::text); end if;
  perform pg_temp.sign_in(a1);
  total := total + 1; if pg_temp.cnt(format('select * from public.messages where student_id = %L', s1)) <> 2 then failed := array_append(failed, 'admin cannot read conversation'::text); end if;
  perform pg_temp.sign_in(o2);
  total := total + 1; if pg_temp.cnt('select * from public.messages') <> 0 then failed := array_append(failed, 'owner B reads messages of A'::text); end if;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt(format('select * from public.notifications where kind = %L', 'message')) < 1 then failed := array_append(failed, 'parent not notified of reply message'::text); end if;
  total := total + 1; if pg_temp.run(format('delete from public.messages where body = %L', 'Waalaikumsalam')) > 0 then failed := array_append(failed, 'parent deleted teacher''s message'::text); end if;

  -- ===== family app bridge: one-time code → read-only key for ONE child =====
  perform pg_temp.sign_in(p1);
  bcode := (public.bridge_new_code(s1))->>'code';
  total := total + 1; if bcode is null or length(bcode) <> 9 then failed := array_append(failed, 'parent could not make a pairing code'::text); end if;
  total := total + 1; if pg_temp.run(format('select public.bridge_new_code(%L)', s2)) <> -1 then failed := array_append(failed, 'parent made a code for another child'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.bridge_codes') > 0 then failed := array_append(failed, 'pairing codes are readable'::text); end if;
  perform pg_temp.sign_in(t1);
  total := total + 1; if pg_temp.run(format('select public.bridge_new_code(%L)', s1)) <> -1 then failed := array_append(failed, 'teacher made a pairing code'::text); end if;
  perform pg_temp.sign_in(null);  -- the family app has no Bintang Class sign-in
  total := total + 1; if pg_temp.run(format('select public.bridge_claim(%L)', 'AAAA-AAAA')) <> -1 then failed := array_append(failed, 'wrong pairing code accepted'::text); end if;
  btoken := (public.bridge_claim(lower(bcode)))->>'token';
  total := total + 1; if btoken is null then failed := array_append(failed, 'pairing code could not be claimed'::text); end if;
  total := total + 1; if pg_temp.run(format('select public.bridge_claim(%L)', bcode)) <> -1 then failed := array_append(failed, 'pairing code worked twice'::text); end if;
  bfeed := public.bridge_feed(btoken, null);
  total := total + 1; if bfeed->>'child' is null or bfeed ? 'student_id' or bfeed::text like '%' || s2::text || '%' then failed := array_append(failed, 'feed shows the wrong child or ids'::text); end if;
  total := total + 1; if jsonb_array_length(bfeed->'attendance') < 1 then failed := array_append(failed, 'feed misses attendance'::text); end if;
  total := total + 1; if pg_temp.run(format('select public.bridge_feed(%L, null)', 'not-a-key')) <> -1 then failed := array_append(failed, 'feed opened with a made-up key'::text); end if;
  total := total + 1; if pg_temp.cnt('select id from public.bridge_links') > 0 then failed := array_append(failed, 'anon reads bridge links'::text); end if;
  perform pg_temp.sign_in(p2);
  total := total + 1; if pg_temp.cnt('select id from public.bridge_links') <> 0 then failed := array_append(failed, 'other parent sees bridge links'::text); end if;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt('select id, label from public.bridge_links') <> 1 then failed := array_append(failed, 'parent cannot see own child''s link'::text); end if;
  total := total + 1; if pg_temp.run('select token_hash from public.bridge_links') <> -1 then failed := array_append(failed, 'key hashes are readable'::text); end if;
  perform pg_temp.run(format('select public.bridge_revoke(id) from public.bridge_links where student_id = %L', s1));
  perform pg_temp.sign_in(null);
  total := total + 1; if pg_temp.run(format('select public.bridge_feed(%L, null)', btoken)) <> -1 then failed := array_append(failed, 'feed still works after disconnect'::text); end if;

  -- progress moved the student's book/page
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt(format('select * from public.students where id = %L and page = 5', s1)) <> 1 then failed := array_append(failed, 'progress did not update student page'::text); end if;

  -- ===== admins =====
  perform pg_temp.sign_in(a1);
  total := total + 1; if pg_temp.run(format('update public.centres set name = %L where id = %L', 'Renamed by admin', ca)) > 0 then failed := array_append(failed, 'admin renamed centre'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.memberships set role = %L where centre_id = %L and user_id = %L', 'owner', ca, a1)) > 0 then failed := array_append(failed, 'admin made self owner'::text); end if;
  total := total + 1; if pg_temp.run(format('delete from public.memberships where centre_id = %L and user_id = %L', ca, o1)) > 0 then failed := array_append(failed, 'admin removed owner'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.memberships set role = %L where centre_id = %L and user_id = %L', 'admin', ca, t1)) > 0 then failed := array_append(failed, 'admin promoted teacher to admin'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.invites (centre_id, email, role) values (%L, %L, %L)', ca, 'new@test.bintang', 'admin')) > 0 then failed := array_append(failed, 'admin invited another admin'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.invites (centre_id, email, role) values (%L, %L, %L)', ca, 'newt@test.bintang', 'teacher')) <> 1 then failed := array_append(failed, 'admin cannot invite teacher'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.students (centre_id, full_name, class_id) values (%L, %L, %L)', ca, 'Zahra', c1)) <> 1 then failed := array_append(failed, 'admin cannot add student'::text); end if;

  -- ===== owners =====
  perform pg_temp.sign_in(o1);
  total := total + 1; if pg_temp.run(format('update public.centres set name = %L where id = %L', 'Test Centre A2', ca)) <> 1 then failed := array_append(failed, 'owner cannot rename centre'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.centres set plan = %L where id = %L', 'centre', ca)) > 0 then failed := array_append(failed, 'owner upgraded own plan without paying'::text); end if;
  total := total + 1; if pg_temp.run(format('update public.centres set status = %L where id = %L', 'closed', ca)) > 0 then failed := array_append(failed, 'owner changed own billing status'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.guardians (centre_id, student_id, user_id) values (%L, %L, %L)', ca, s2, x)) > 0 then failed := array_append(failed, 'owner linked a non-member as guardian'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.invites (centre_id, email, role, student_id) values (%L, %L, %L, %L)', ca, 'p@test.bintang', 'parent', sb)) > 0 then failed := array_append(failed, 'invite linked to other centre''s student'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.crm_accounts') <> 0 then failed := array_append(failed, 'owner sees CRM'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.platform_centre_stats()') <> -1 then failed := array_append(failed, 'centre owner reads platform stats'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.activity_log where centre_id = %L and table_name = %L and actor = %L', ca, 'students', o1)) < 3 then failed := array_append(failed, 'activity log missing student changes'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.activity_log where centre_id = %L and changes ? %L', ca, 'token')) <> 0 then failed := array_append(failed, 'invite token copied into activity log'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from storage.objects where bucket_id = %L and name like %L', 'recordings', ca || '/%')) <> 1 then failed := array_append(failed, 'owner cannot hear centre recordings'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.activity_log (centre_id, action, table_name) values (%L, %L, %L)', ca, 'insert', 'fake')) > 0 then failed := array_append(failed, 'activity log writable through API'::text); end if;

  -- removing a parent from the centre also removes their access to the child
  total := total + 1; if pg_temp.run(format('delete from public.memberships where centre_id = %L and user_id = %L', ca, p1)) <> 1 then failed := array_append(failed, 'owner cannot remove parent'::text); end if;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.cnt('select * from public.students') <> 0 then failed := array_append(failed, 'removed parent still sees child'::text); end if;
  perform pg_temp.sign_in(o1);

  -- invite flow: owner invites p2 as parent of s2
  insert into public.invites (centre_id, email, role, student_id) values (ca, 'p2@test.bintang', 'parent', s2) returning token into inv_token;
  perform pg_temp.sign_in(x);
  total := total + 1; if pg_temp.run(format('select public.accept_invite(%L)', inv_token)) <> -1 then failed := array_append(failed, 'invite accepted by wrong email'::text); end if;
  perform pg_temp.sign_in(null);
  total := total + 1; if pg_temp.cnt(format('select * from public.invite_info(%L)', inv_token)) <> 1 then failed := array_append(failed, 'invite_info not readable before sign-in'::text); end if;
  perform pg_temp.sign_in(p2);
  total := total + 1; if pg_temp.run(format('select public.accept_invite(%L)', inv_token)) = -1 then failed := array_append(failed, 'invitee cannot accept'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.students') <> 1 then failed := array_append(failed, 'parent does not see child after invite'::text); end if;
  total := total + 1; if pg_temp.run(format('select public.accept_invite(%L)', inv_token)) <> -1 then failed := array_append(failed, 'invite reusable'::text); end if;

  -- ===== one Bintang account: codes for the kids app =====
  perform pg_temp.sign_out();
  update auth.users set email_confirmed_at = now() where id = p1;
  perform pg_temp.sign_in(p2);
  total := total + 1; if pg_temp.run(format('select public.connect_new_code(%L, %L)', capp, cchallenge)) <> -1 then failed := array_append(failed, 'unconfirmed email got a sign-in code'::text); end if;
  perform pg_temp.sign_in(null);
  total := total + 1; if pg_temp.run(format('select public.connect_new_code(%L, %L)', capp, cchallenge)) <> -1 then failed := array_append(failed, 'signed-out visitor got a sign-in code'::text); end if;
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.run(format('select public.connect_new_code(%L, %L)', 'https://evil.example/auth/bintang', cchallenge)) <> -1 then failed := array_append(failed, 'sign-in code made for an unknown address'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.connect_codes') <> -1 then failed := array_append(failed, 'sign-in codes readable'::text); end if;
  total := total + 1; if pg_temp.run('insert into public.connect_apps values (''https://evil.example/x'', ''x'')') <> -1 then failed := array_append(failed, 'anyone can add an app'::text); end if;
  ccode := public.connect_new_code(capp, cchallenge);
  perform pg_temp.sign_in(null);
  total := total + 1; if public.connect_redeem(ccode, 'wrong', capp) is not null then failed := array_append(failed, 'sign-in code worked with the wrong secret'::text); end if;
  total := total + 1; if public.connect_redeem(ccode, cverifier, capp) is not null then failed := array_append(failed, 'sign-in code survived a failed try'::text); end if;
  perform pg_temp.sign_in(p1);
  ccode := public.connect_new_code(capp, cchallenge);
  perform pg_temp.sign_in(null);
  total := total + 1; if public.connect_redeem(ccode, cverifier, 'https://bintangkids.vercel.app/auth/bintang') is not null then failed := array_append(failed, 'sign-in code worked for another address'::text); end if;
  perform pg_temp.sign_in(p1);
  ccode := public.connect_new_code(capp, cchallenge);
  perform pg_temp.sign_out();
  update public.connect_codes set expires_at = now() - interval '1 second';
  perform pg_temp.sign_in(null);
  total := total + 1; if public.connect_redeem(ccode, cverifier, capp) is not null then failed := array_append(failed, 'expired sign-in code worked'::text); end if;
  perform pg_temp.sign_in(p1);
  ccode := public.connect_new_code(capp, cchallenge);
  perform pg_temp.sign_in(null);
  who := public.connect_redeem(ccode, cverifier, capp);
  total := total + 1; if who ->> 'id' is distinct from p1::text or who ->> 'email' is distinct from 'p1@test.bintang' then failed := array_append(failed, 'sign-in code did not return its owner'::text); end if;
  total := total + 1; if public.connect_redeem(ccode, cverifier, capp) is not null then failed := array_append(failed, 'sign-in code reusable'::text); end if;

  -- ===== Parent HQ profiles =====
  perform pg_temp.sign_in(p1);
  total := total + 1; if pg_temp.run('insert into public.parent_hq (doc) values (''{"kids":[]}'')') <> 1 then failed := array_append(failed, 'cannot save own Parent HQ profiles'::text); end if;
  perform pg_temp.sign_in(x);
  total := total + 1; if pg_temp.cnt('select * from public.parent_hq') <> 0 then failed := array_append(failed, 'reads another person''s Parent HQ profiles'::text); end if;
  total := total + 1; if pg_temp.run('update public.parent_hq set doc = ''{}''') <> 0 then failed := array_append(failed, 'changes another person''s Parent HQ profiles'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.parent_hq (user_id, doc) values (%L, ''{}'')', p2)) <> -1 then failed := array_append(failed, 'saves Parent HQ profiles as someone else'::text); end if;
  perform pg_temp.sign_in(null);
  total := total + 1; if pg_temp.cnt('select * from public.parent_hq') <> -1 then failed := array_append(failed, 'signed-out visitor reads Parent HQ profiles'::text); end if;

  -- ===== platform admin =====
  perform pg_temp.sign_in(pa);
  total := total + 1; if pg_temp.cnt(format('select * from public.centres where id in (%L, %L)', ca, cb)) <> 2 then failed := array_append(failed, 'platform admin cannot see centres'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.crm_accounts where centre_id in (%L, %L)', ca, cb)) <> 2 then failed := array_append(failed, 'sign-ups missing from CRM'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from public.students where centre_id = %L', ca)) <> 0 then failed := array_append(failed, 'platform admin reads children''s records'::text); end if;
  total := total + 1; if pg_temp.cnt(format('select * from storage.objects where bucket_id = %L', 'recordings')) <> 0 then failed := array_append(failed, 'platform admin hears children''s recordings'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.platform_centre_stats()') < 2 then failed := array_append(failed, 'platform admin cannot see centre stats'::text); end if;
  total := total + 1; if pg_temp.cnt('select * from public.platform_daily_activity(30)') <> 30 then failed := array_append(failed, 'platform admin cannot see daily activity'::text); end if;
  perform pg_temp.sign_in(x);
  total := total + 1; if pg_temp.cnt(format('select * from storage.objects where bucket_id = %L', 'recordings')) <> 0 then failed := array_append(failed, 'outsider hears recordings'::text); end if;
  perform pg_temp.sign_in(pa);
  total := total + 1; if pg_temp.run(format('update public.centres set status = %L where id = %L', 'read_only', ca)) <> 1 then failed := array_append(failed, 'platform admin cannot suspend centre'::text); end if;

  perform pg_temp.sign_in(o1);
  total := total + 1; if pg_temp.run(format('update public.centres set status = %L where id = %L', 'active', ca)) > 0 then failed := array_append(failed, 'owner lifted own suspension'::text); end if;

  -- read-only centre: reads still work, writes stop
  perform pg_temp.sign_in(t1);
  total := total + 1; if pg_temp.cnt(format('select * from public.students where centre_id = %L', ca)) < 2 then failed := array_append(failed, 'read-only centre hides data'::text); end if;
  total := total + 1; if pg_temp.run(format('insert into public.attendance (centre_id, student_id, day, present, marked_by) values (%L, %L, current_date - 1, true, %L)', ca, s2, t1)) > 0 then failed := array_append(failed, 'read-only centre still accepts writes'::text); end if;

  perform pg_temp.sign_out();
  if array_length(failed, 1) is null then
    raise exception 'RLS TESTS PASSED: %/%', total, total;
  else
    raise exception 'RLS TESTS FAILED: %/% failed: %', array_length(failed, 1), total, array_to_string(failed, '; ');
  end if;
end
$test$;
