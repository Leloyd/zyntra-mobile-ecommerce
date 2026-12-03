ALTER TABLE public.users
ADD COLUMN IF NOT EXISTS auth_user_id uuid;

ALTER TABLE public.users
ALTER COLUMN password DROP NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'users_auth_user_id_fkey'
      AND conrelid = 'public.users'::regclass
  ) THEN
    ALTER TABLE public.users
    ADD CONSTRAINT users_auth_user_id_fkey
    FOREIGN KEY (auth_user_id)
    REFERENCES auth.users (id)
    ON DELETE SET NULL;
  END IF;
END
$$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_users_auth_user_id
ON public.users (auth_user_id)
WHERE auth_user_id IS NOT NULL;

UPDATE public.users AS u
SET
  auth_user_id = au.id,
  email_verified = CASE WHEN au.email_confirmed_at IS NOT NULL THEN 1 ELSE u.email_verified END,
  email_verified_at = COALESCE(u.email_verified_at, au.email_confirmed_at)
FROM auth.users AS au
WHERE u.auth_user_id IS NULL
  AND lower(u.email) = lower(au.email);

INSERT INTO public.users (
  auth_user_id,
  role_id,
  firstname,
  lastname,
  email,
  password,
  phone,
  email_verified,
  email_verified_at,
  status
)
SELECT
  au.id,
  2,
  NULLIF(au.raw_user_meta_data ->> 'first_name', ''),
  NULLIF(au.raw_user_meta_data ->> 'last_name', ''),
  au.email,
  '__SUPABASE_AUTH__',
  NULLIF(COALESCE(au.phone, au.raw_user_meta_data ->> 'phone'), ''),
  CASE WHEN au.email_confirmed_at IS NOT NULL THEN 1 ELSE 0 END,
  au.email_confirmed_at,
  1
FROM auth.users AS au
WHERE NOT EXISTS (
  SELECT 1
  FROM public.users AS u
  WHERE u.auth_user_id = au.id
     OR lower(u.email) = lower(au.email)
);

CREATE OR REPLACE FUNCTION public.sync_auth_user_to_public_users()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
BEGIN
  UPDATE public.users AS u
  SET
    auth_user_id = NEW.id,
    email = NEW.email,
    firstname = COALESCE(u.firstname, NULLIF(NEW.raw_user_meta_data ->> 'first_name', '')),
    lastname = COALESCE(u.lastname, NULLIF(NEW.raw_user_meta_data ->> 'last_name', '')),
    phone = COALESCE(u.phone, NULLIF(COALESCE(NEW.phone, NEW.raw_user_meta_data ->> 'phone'), '')),
    email_verified = CASE WHEN NEW.email_confirmed_at IS NOT NULL THEN 1 ELSE u.email_verified END,
    email_verified_at = COALESCE(u.email_verified_at, NEW.email_confirmed_at)
  WHERE u.auth_user_id = NEW.id
     OR (u.auth_user_id IS NULL AND lower(u.email) = lower(NEW.email));

  IF NOT FOUND THEN
    INSERT INTO public.users (
      auth_user_id,
      role_id,
      firstname,
      lastname,
      email,
      password,
      phone,
      email_verified,
      email_verified_at,
      status
    )
    VALUES (
      NEW.id,
      2,
      NULLIF(NEW.raw_user_meta_data ->> 'first_name', ''),
      NULLIF(NEW.raw_user_meta_data ->> 'last_name', ''),
      NEW.email,
      '__SUPABASE_AUTH__',
      NULLIF(COALESCE(NEW.phone, NEW.raw_user_meta_data ->> 'phone'), ''),
      CASE WHEN NEW.email_confirmed_at IS NOT NULL THEN 1 ELSE 0 END,
      NEW.email_confirmed_at,
      1
    );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_changed ON auth.users;

CREATE TRIGGER on_auth_user_changed
AFTER INSERT OR UPDATE ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.sync_auth_user_to_public_users();
