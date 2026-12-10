-- Manual check for the users/agencies guards (20261205000100 §6-7).
-- Run against a freshly replayed DB (tools/replay-migrations.sh keeps none; use
-- STOP=1 replay into a named DB), then compare each "expect" line with psql output.
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON agencies FROM authenticated;
GRANT UPDATE (name, legal_name, domain, website, logo_url, brand_color, support_email, mailing_address, can_spam_address, ai_transparency_enabled, portal_domain) ON agencies TO authenticated;
INSERT INTO auth.users(id,email,raw_user_meta_data) VALUES ('22222222-2222-2222-2222-222222222222','ad@a.com','{"agency_name":"Agency A"}');
INSERT INTO auth.users(id,email) VALUES ('33333333-3333-3333-3333-333333333333','o@b.com');
INSERT INTO team_invitations(agency_id,email,role,invited_by) SELECT agency_id,'r@x.com','recruiter',id FROM users WHERE email='ad@a.com';
INSERT INTO auth.users(id,email) VALUES ('11111111-1111-1111-1111-111111111111','r@x.com');
\echo S1 expect r@x.com recruiter in Agency A; 2 agencies
SELECT u.email, u.role, a.name FROM users u JOIN agencies a ON a.id=u.agency_id ORDER BY u.email;
SELECT count(*) AS agencies FROM agencies;
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false) \gset
\echo R0 expect 0 / no error
SELECT count(*) FROM candidates;
\echo T1 self-promote expect ERROR
UPDATE users SET role='owner' WHERE id=auth.uid();
\echo T2 move agency expect ERROR
UPDATE users SET agency_id=(SELECT id FROM agencies LIMIT 1 OFFSET 0) WHERE id=auth.uid() AND false;
UPDATE users SET agency_id='00000000-0000-0000-0000-000000000000' WHERE id=auth.uid();
\echo T3 own name expect UPDATE 1
UPDATE users SET full_name='Rec 2' WHERE id=auth.uid();
\echo T4 set plan expect permission denied
UPDATE agencies SET plan='enterprise';
\echo T5 agency name as recruiter expect UPDATE 0
UPDATE agencies SET name='X';
RESET ROLE;
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false) \gset
\echo T6 owner promotes expect UPDATE 1
UPDATE users SET role='senior_recruiter' WHERE id='11111111-1111-1111-1111-111111111111';
\echo T7 owner renames agency expect UPDATE 1
UPDATE agencies SET name='Agency A2';
\echo T8 other agency user expect UPDATE 0
UPDATE users SET role='recruiter' WHERE id='33333333-3333-3333-3333-333333333333';
\echo T9 owner sees other agency expect 0
SELECT count(*) FROM agencies WHERE name='b.com';
\echo T10 tag in own agency expect INSERT 0 1
INSERT INTO tags(agency_id,name,category) VALUES (current_agency_id(),'Python','skills');
\echo T11 tag in other agency expect ERROR
INSERT INTO tags(agency_id,name) SELECT agency_id,'x' FROM users WHERE id='33333333-3333-3333-3333-333333333333';
RESET ROLE;
SELECT email, role, full_name FROM users ORDER BY email; SELECT name, plan FROM agencies ORDER BY name;
