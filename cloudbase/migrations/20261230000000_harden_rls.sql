-- 宠迹云端权限加固（可重复执行）
--
-- 之前所有表都是 USING (true)：任何人拿到 App 里的环境 ID 就能读写全部数据。
-- 执行后：家庭数据只有成员可读写；手机号只有本人可见；动态按可见范围返回。
--
-- 执行顺序：先把所有家人的 App 升级到带「123456-ABCD-EFGH」配对码的版本，再执行本文件。
-- 旧版 App 在执行后无法加入家庭、搜索好友。
-- 回滚：执行 rollback_harden_rls.sql。

BEGIN;

-- ---------- 基础判断函数 ----------
-- SECURITY DEFINER：策略里要查别的表，用函数所有者身份查，避免策略互相递归。

CREATE OR REPLACE FUNCTION chongji_uid() RETURNS text
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT nullif(auth.uid()::text, '')
$$;

-- 当前用户在某家庭的角色：manage / edit / view；不是成员返回 null。
CREATE OR REPLACE FUNCTION chongji_family_role(p_code text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT CASE WHEN f.owner_uid = chongji_uid() THEN 'manage' ELSE (
    SELECT m->>'role' FROM jsonb_array_elements(f.members) m
    WHERE m->>'uid' = chongji_uid() LIMIT 1) END
  FROM families f WHERE f.code = p_code AND chongji_uid() IS NOT NULL
$$;

CREATE OR REPLACE FUNCTION chongji_is_friend(p_sub text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM friendships WHERE status = 'accepted' AND (
    (requester_sub = chongji_uid() AND addressee_sub = p_sub) OR
    (addressee_sub = chongji_uid() AND requester_sub = p_sub)))
$$;

CREATE OR REPLACE FUNCTION chongji_owns_moment(p_id text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM public_moments
                 WHERE id = p_id AND owner_sub = chongji_uid())
$$;

CREATE OR REPLACE FUNCTION chongji_can_see_moment(p_id text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM public_moments WHERE id = p_id AND (
    owner_sub = chongji_uid() OR visibility = 'public' OR
    (visibility = 'friends' AND chongji_is_friend(owner_sub))))
$$;

-- ---------- App 调用的函数（/rpc/…） ----------

-- 凭完整家庭暗号（约 80 bit，无法枚举）取一行，加入家庭时用。
DROP FUNCTION IF EXISTS chongji_family_lookup(text);
CREATE FUNCTION chongji_family_lookup(p_code text)
RETURNS TABLE (code text, version integer, members jsonb, data_enc bytea, wrapped jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT f.code, f.version, f.members, f.data_enc, k.wrapped
  FROM families f LEFT JOIN family_keyrings k ON k.code = f.code
  WHERE f.code = p_code AND chongji_uid() IS NOT NULL
$$;

-- 凭暗号把自己登记为成员；已是成员则不变（不会改自己的角色）。
DROP FUNCTION IF EXISTS chongji_family_join(text, text);
CREATE FUNCTION chongji_family_join(p_code text, p_name text)
RETURNS TABLE (version integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
BEGIN
  IF chongji_uid() IS NULL THEN RAISE EXCEPTION '请先登录'; END IF;
  PERFORM 1 FROM families f WHERE f.code = p_code FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '家庭不存在或已解散'; END IF;
  IF chongji_family_role(p_code) IS NULL THEN
    PERFORM set_config('chongji.joining', '1', true);
    UPDATE families f SET
      members = f.members || jsonb_build_object(
        'uid', chongji_uid(), 'name', left(p_name, 50),
        'role', 'edit', 'addedAt', now()),
      version = f.version + 1, updated_at = now(), updated_by = left(p_name, 50)
    WHERE f.code = p_code;
    PERFORM set_config('chongji.joining', '', true);
  END IF;
  RETURN QUERY SELECT f.version FROM families f WHERE f.code = p_code;
END $$;

-- 配对码前 6 位 → 密钥包（解开还需要从不上传的后 8 位）。
DROP FUNCTION IF EXISTS chongji_pair_lookup(text);
CREATE FUNCTION chongji_pair_lookup(p_locator text)
RETURNS TABLE (id text, wrapped_key jsonb, expires_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT id, wrapped_key, expires_at FROM family_pair_codes
  WHERE pair_code = p_locator AND used_at IS NULL AND expires_at > now()
    AND wrapped_key ? 'fc' AND chongji_uid() IS NOT NULL
  ORDER BY created_at DESC LIMIT 5
$$;

-- 领取一次性配对码：删到了才返回一行。
DROP FUNCTION IF EXISTS chongji_pair_consume(text);
CREATE FUNCTION chongji_pair_consume(p_id text) RETURNS TABLE (id text)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  DELETE FROM family_pair_codes p
  WHERE p.id = p_id AND p.used_at IS NULL AND p.expires_at > now()
    AND chongji_uid() IS NOT NULL
  RETURNING p.id
$$;

-- 按完整手机号找人，只返回身份和昵称。
DROP FUNCTION IF EXISTS chongji_find_user(text);
CREATE FUNCTION chongji_find_user(p_phone text) RETURNS TABLE (sub text, name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT sub, name FROM users
  WHERE phone = p_phone AND p_phone <> '' AND chongji_uid() IS NOT NULL
$$;

-- 批量取昵称；没填昵称的只给手机尾号 4 位。
DROP FUNCTION IF EXISTS chongji_user_names(text[]);
CREATE FUNCTION chongji_user_names(p_subs text[])
RETURNS TABLE (sub text, name text, phone text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT sub, name, CASE WHEN name = '' THEN right(phone, 4) END FROM users
  WHERE sub = ANY (p_subs[1:50]) AND chongji_uid() IS NOT NULL
$$;

-- ---------- 触发器：策略管不到的列级规则 ----------

-- 非主人不能改成员表和归属（成员只能更新数据、版本）。
CREATE OR REPLACE FUNCTION chongji_guard_family() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF chongji_uid() IS NULL OR OLD.owner_uid = chongji_uid() THEN
    IF chongji_uid() IS NOT NULL AND NEW.owner_uid <> OLD.owner_uid THEN
      RAISE EXCEPTION '不能转移家庭归属';
    END IF;
    RETURN NEW;
  END IF;
  IF coalesce(current_setting('chongji.joining', true), '') = '1' THEN
    RETURN NEW;
  END IF;
  IF NEW.members IS DISTINCT FROM OLD.members OR NEW.owner_uid <> OLD.owner_uid
     OR NEW.code <> OLD.code THEN
    RAISE EXCEPTION '只有主人可以管理成员';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS chongji_guard_family ON families;
CREATE TRIGGER chongji_guard_family BEFORE UPDATE ON families
  FOR EACH ROW EXECUTE FUNCTION chongji_guard_family();

-- 好友申请只能改状态，不能改双方身份（否则可伪造好友关系看别人动态）。
CREATE OR REPLACE FUNCTION chongji_guard_friendship() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.id <> OLD.id OR NEW.requester_sub <> OLD.requester_sub
     OR NEW.addressee_sub <> OLD.addressee_sub THEN
    RAISE EXCEPTION '不能修改好友双方';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS chongji_guard_friendship ON friendships;
CREATE TRIGGER chongji_guard_friendship BEFORE UPDATE ON friendships
  FOR EACH ROW EXECUTE FUNCTION chongji_guard_friendship();

-- 赞/评论数由数据库统计：加固后别人不能直接改动态行。
CREATE OR REPLACE FUNCTION chongji_count_social() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE mid text := coalesce(NEW.moment_id, OLD.moment_id);
BEGIN
  IF TG_TABLE_NAME = 'moment_likes' THEN
    UPDATE public_moments SET like_count =
      (SELECT count(*) FROM moment_likes WHERE moment_id = mid) WHERE id = mid;
  ELSE
    UPDATE public_moments SET comment_count =
      (SELECT count(*) FROM moment_comments WHERE moment_id = mid) WHERE id = mid;
  END IF;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS chongji_count_likes ON moment_likes;
CREATE TRIGGER chongji_count_likes AFTER INSERT OR DELETE ON moment_likes
  FOR EACH ROW EXECUTE FUNCTION chongji_count_social();
DROP TRIGGER IF EXISTS chongji_count_comments ON moment_comments;
CREATE TRIGGER chongji_count_comments AFTER INSERT OR DELETE ON moment_comments
  FOR EACH ROW EXECUTE FUNCTION chongji_count_social();

-- 删动态时连带删图片、赞、评论。
CREATE OR REPLACE FUNCTION chongji_moment_cleanup() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  DELETE FROM social_images WHERE moment_id = OLD.id;
  DELETE FROM moment_likes WHERE moment_id = OLD.id;
  DELETE FROM moment_comments WHERE moment_id = OLD.id;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS chongji_moment_cleanup ON public_moments;
CREATE TRIGGER chongji_moment_cleanup AFTER DELETE ON public_moments
  FOR EACH ROW EXECUTE FUNCTION chongji_moment_cleanup();

-- ---------- 策略：先清掉这些表上的全部旧策略 ----------

DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT policyname, tablename FROM pg_policies
    WHERE schemaname = 'public' AND tablename IN (
      'families','family_keyrings','family_images','family_pair_codes','users',
      'friendships','public_moments','moment_likes','moment_comments','social_images')
  LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', r.policyname, r.tablename);
  END LOOP;
END $$;

ALTER TABLE families ENABLE ROW LEVEL SECURITY;
ALTER TABLE family_keyrings ENABLE ROW LEVEL SECURITY;
ALTER TABLE family_images ENABLE ROW LEVEL SECURITY;
ALTER TABLE family_pair_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
ALTER TABLE friendships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public_moments ENABLE ROW LEVEL SECURITY;
ALTER TABLE moment_likes ENABLE ROW LEVEL SECURITY;
ALTER TABLE moment_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE social_images ENABLE ROW LEVEL SECURITY;

-- 角色同时写 anon 和 authenticated：匿名登录用户映射到哪个角色由平台决定，
-- 真正的门槛是 chongji_uid()（没登录时为 null，全部条件不成立）。

-- 家庭
CREATE POLICY families_select ON families FOR SELECT TO anon, authenticated
  USING (owner_uid = (SELECT chongji_uid()) OR chongji_family_role(code) IS NOT NULL);
CREATE POLICY families_insert ON families FOR INSERT TO anon, authenticated
  WITH CHECK (owner_uid = (SELECT chongji_uid()));
CREATE POLICY families_update ON families FOR UPDATE TO anon, authenticated
  USING (chongji_family_role(code) IN ('manage', 'edit'))
  WITH CHECK (chongji_family_role(code) IN ('manage', 'edit'));
CREATE POLICY families_delete ON families FOR DELETE TO anon, authenticated
  USING (owner_uid = (SELECT chongji_uid()));

CREATE POLICY keyrings_select ON family_keyrings FOR SELECT TO anon, authenticated
  USING (chongji_family_role(code) IS NOT NULL);
CREATE POLICY keyrings_insert ON family_keyrings FOR INSERT TO anon, authenticated
  WITH CHECK (chongji_family_role(code) = 'manage');
CREATE POLICY keyrings_update ON family_keyrings FOR UPDATE TO anon, authenticated
  USING (chongji_family_role(code) = 'manage')
  WITH CHECK (chongji_family_role(code) = 'manage');

CREATE POLICY family_images_select ON family_images FOR SELECT TO anon, authenticated
  USING (chongji_family_role(code) IS NOT NULL);
CREATE POLICY family_images_insert ON family_images FOR INSERT TO anon, authenticated
  WITH CHECK (chongji_family_role(code) IN ('manage', 'edit'));
CREATE POLICY family_images_update ON family_images FOR UPDATE TO anon, authenticated
  USING (chongji_family_role(code) IN ('manage', 'edit'))
  WITH CHECK (chongji_family_role(code) IN ('manage', 'edit'));
CREATE POLICY family_images_delete ON family_images FOR DELETE TO anon, authenticated
  USING (chongji_family_role(code) IN ('manage', 'edit'));

CREATE POLICY pair_codes_owner ON family_pair_codes FOR ALL TO anon, authenticated
  USING (chongji_family_role(family_code) = 'manage')
  WITH CHECK (chongji_family_role(family_code) = 'manage');

-- 用户：只能看和改自己这一行
CREATE POLICY users_self ON users FOR ALL TO anon, authenticated
  USING (sub = (SELECT chongji_uid())) WITH CHECK (sub = (SELECT chongji_uid()));

-- 好友
CREATE POLICY friendships_select ON friendships FOR SELECT TO anon, authenticated
  USING ((SELECT chongji_uid()) IN (requester_sub, addressee_sub));
CREATE POLICY friendships_insert ON friendships FOR INSERT TO anon, authenticated
  WITH CHECK (requester_sub = (SELECT chongji_uid()) AND status = 'pending'
              AND addressee_sub <> requester_sub);
CREATE POLICY friendships_update ON friendships FOR UPDATE TO anon, authenticated
  USING (addressee_sub = (SELECT chongji_uid()))
  WITH CHECK (addressee_sub = (SELECT chongji_uid()));
CREATE POLICY friendships_delete ON friendships FOR DELETE TO anon, authenticated
  USING ((SELECT chongji_uid()) IN (requester_sub, addressee_sub));

-- 动态（策略里直接写条件，不调 can_see：新插入的行对函数还不可见）
CREATE POLICY moments_select ON public_moments FOR SELECT TO anon, authenticated
  USING ((SELECT chongji_uid()) IS NOT NULL AND (
    owner_sub = (SELECT chongji_uid()) OR visibility = 'public' OR
    (visibility = 'friends' AND chongji_is_friend(owner_sub))));
CREATE POLICY moments_insert ON public_moments FOR INSERT TO anon, authenticated
  WITH CHECK (owner_sub = (SELECT chongji_uid()));
CREATE POLICY moments_update ON public_moments FOR UPDATE TO anon, authenticated
  USING (owner_sub = (SELECT chongji_uid()))
  WITH CHECK (owner_sub = (SELECT chongji_uid()));
CREATE POLICY moments_delete ON public_moments FOR DELETE TO anon, authenticated
  USING (owner_sub = (SELECT chongji_uid()));

CREATE POLICY social_images_select ON social_images FOR SELECT TO anon, authenticated
  USING ((SELECT chongji_uid()) IS NOT NULL AND chongji_can_see_moment(moment_id));
CREATE POLICY social_images_insert ON social_images FOR INSERT TO anon, authenticated
  WITH CHECK (chongji_owns_moment(moment_id));
CREATE POLICY social_images_update ON social_images FOR UPDATE TO anon, authenticated
  USING (chongji_owns_moment(moment_id)) WITH CHECK (chongji_owns_moment(moment_id));
CREATE POLICY social_images_delete ON social_images FOR DELETE TO anon, authenticated
  USING (chongji_owns_moment(moment_id));

CREATE POLICY likes_select ON moment_likes FOR SELECT TO anon, authenticated
  USING ((SELECT chongji_uid()) IS NOT NULL AND chongji_can_see_moment(moment_id));
CREATE POLICY likes_insert ON moment_likes FOR INSERT TO anon, authenticated
  WITH CHECK (liker_sub = (SELECT chongji_uid()) AND chongji_can_see_moment(moment_id));
CREATE POLICY likes_update ON moment_likes FOR UPDATE TO anon, authenticated
  USING (liker_sub = (SELECT chongji_uid())) WITH CHECK (liker_sub = (SELECT chongji_uid()));
CREATE POLICY likes_delete ON moment_likes FOR DELETE TO anon, authenticated
  USING (liker_sub = (SELECT chongji_uid()));

CREATE POLICY comments_select ON moment_comments FOR SELECT TO anon, authenticated
  USING ((SELECT chongji_uid()) IS NOT NULL AND chongji_can_see_moment(moment_id));
CREATE POLICY comments_insert ON moment_comments FOR INSERT TO anon, authenticated
  WITH CHECK (author_sub = (SELECT chongji_uid()) AND chongji_can_see_moment(moment_id));
CREATE POLICY comments_delete ON moment_comments FOR DELETE TO anon, authenticated
  USING (author_sub = (SELECT chongji_uid()) OR chongji_owns_moment(moment_id));

-- ---------- 函数执行权限 ----------

DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'chongji\_%'
      AND p.prorettype <> 'trigger'::regtype
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated', f);
  END LOOP;
END $$;

-- 旧版配对码：明文码和密钥存在同一行，全部作废。
DELETE FROM family_pair_codes WHERE NOT (wrapped_key ? 'fc');
-- 旧版没绑手机的用户存成空串，会撞唯一约束。
UPDATE users SET phone = NULL WHERE phone = '';

COMMIT;

NOTIFY pgrst, 'reload schema';
