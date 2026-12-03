-- 사업자등록증 보관함: 명함 수첩 옆 탭. 계약서 작성 요청에서 인식하면 자동 등록, 직접 등록도 가능.
-- 로그인은 커스텀 users 테이블(anon 키)이라 auth.uid() RLS 는 쓸 수 없다 (business_cards 와 같음).
-- 비공개는 앱·웹에서 created_by / admin 으로 거르고, 수정은 작성자·관리자만.

CREATE TABLE IF NOT EXISTS public.business_licenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_name text NOT NULL DEFAULT '',
  -- 숫자 10자리만 (하이픈 없이)
  biz_no text NOT NULL DEFAULT '',
  representative text NOT NULL DEFAULT '',
  address text NOT NULL DEFAULT '',
  memo text NOT NULL DEFAULT '',
  image_url text NOT NULL DEFAULT '',
  -- image/jpeg, application/pdf ...
  content_type text NOT NULL DEFAULT '',
  -- 'contract' (계약서 요청에서 자동) / 'manual'
  source text NOT NULL DEFAULT 'manual',
  visibility text NOT NULL DEFAULT 'team'
    CHECK (visibility IN ('team', 'private')),
  created_by text NOT NULL,
  created_by_name text NOT NULL DEFAULT '',
  updated_by text NOT NULL DEFAULT '',
  updated_by_name text NOT NULL DEFAULT '',
  search_text text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz
);

CREATE INDEX IF NOT EXISTS business_licenses_updated_idx
  ON public.business_licenses (deleted_at, updated_at DESC);
CREATE INDEX IF NOT EXISTS business_licenses_created_by_idx
  ON public.business_licenses (created_by, deleted_at);
-- 같은 사업자번호는 한 장만 (지운 것은 제외)
CREATE UNIQUE INDEX IF NOT EXISTS business_licenses_biz_no_uniq
  ON public.business_licenses (biz_no)
  WHERE deleted_at IS NULL AND biz_no <> '';
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE INDEX IF NOT EXISTS business_licenses_search_idx
  ON public.business_licenses USING gin (search_text gin_trgm_ops);

COMMENT ON TABLE public.business_licenses IS '사업자등록증 보관함. visibility=team 은 로그인 사용자 공유, private 은 작성자·관리자만.';

CREATE OR REPLACE FUNCTION public.business_licenses_touch_search()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.biz_no := regexp_replace(coalesce(NEW.biz_no, ''), '[^0-9]', '', 'g');
  NEW.search_text := lower(concat_ws(
    ' ',
    NEW.company_name,
    NEW.biz_no,
    CASE WHEN length(NEW.biz_no) = 10
      THEN substr(NEW.biz_no, 1, 3) || '-' || substr(NEW.biz_no, 4, 2) || '-' || substr(NEW.biz_no, 6)
      ELSE '' END,
    NEW.representative,
    NEW.address,
    NEW.memo,
    NEW.created_by_name
  ));
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS business_licenses_touch_search ON public.business_licenses;
CREATE TRIGGER business_licenses_touch_search
  BEFORE INSERT OR UPDATE ON public.business_licenses
  FOR EACH ROW
  EXECUTE FUNCTION public.business_licenses_touch_search();

ALTER TABLE public.business_licenses ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE tablename = 'business_licenses' AND policyname = 'business_licenses_all'
  ) THEN
    CREATE POLICY business_licenses_all ON public.business_licenses
      FOR ALL USING (true) WITH CHECK (true);
  END IF;
END $$;
