-- 回滚 20261230000000_harden_rls.sql：恢复到「全部放开」的旧状态。
-- 仅在加固后 App 无法使用时临时执行；放开期间数据对外可读写。
BEGIN;
DROP TRIGGER IF EXISTS chongji_guard_family ON families;
DROP TRIGGER IF EXISTS chongji_guard_friendship ON friendships;
DROP TRIGGER IF EXISTS chongji_count_likes ON moment_likes;
DROP TRIGGER IF EXISTS chongji_count_comments ON moment_comments;
DROP TRIGGER IF EXISTS chongji_moment_cleanup ON public_moments;
DO $$
DECLARE r record; t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['families','family_keyrings','family_images',
    'family_pair_codes','users','friendships','public_moments','moment_likes',
    'moment_comments','social_images'] LOOP
    FOR r IN SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = t LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', r.policyname, t);
    END LOOP;
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO anon, authenticated USING (true) WITH CHECK (true)', t || '_all', t);
  END LOOP;
  FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'chongji\_%' LOOP
    EXECUTE format('DROP FUNCTION %s', r.f);
  END LOOP;
END $$;
COMMIT;
NOTIFY pgrst, 'reload schema';
