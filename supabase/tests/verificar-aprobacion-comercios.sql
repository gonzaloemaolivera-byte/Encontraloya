\set ON_ERROR_STOP on

-- Los estados históricos deben conservarse.
DO $$
BEGIN
 IF (SELECT estado_publicacion FROM public.comercios WHERE nombre='Comercio histórico activo') <> 'activo'
    OR (SELECT estado_publicacion FROM public.comercios WHERE nombre='Comercio histórico pausado') <> 'pausado' THEN
   RAISE EXCEPTION 'La migración modificó estados históricos';
 END IF;
 IF (SELECT column_default FROM information_schema.columns WHERE table_schema='public' AND table_name='comercios' AND column_name='estado_publicacion') NOT LIKE '%pendiente%' THEN
   RAISE EXCEPTION 'El valor por defecto no es pendiente';
 END IF;
END $$;

-- Un propietario no puede dar de alta un comercio a nombre de otra cuenta.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SET ROLE authenticated;
DO $$
BEGIN
 BEGIN
   INSERT INTO public.comercios(id,nombre,propietario_id)
   VALUES('20000000-0000-4000-8000-000000000099','Alta a nombre ajeno','00000000-0000-4000-8000-000000000002');
   RAISE EXCEPTION 'Un propietario pudo crear un comercio a nombre de otra cuenta';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 IF EXISTS (SELECT 1 FROM public.comercios WHERE id='20000000-0000-4000-8000-000000000099') THEN
   RAISE EXCEPTION 'Quedó un comercio creado a nombre de otra cuenta';
 END IF;
END $$;
RESET ROLE;

-- Un propietario autenticado no puede publicar al crear ni autoaprobar después.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SET ROLE authenticated;
DO $$
DECLARE v_id uuid := '20000000-0000-4000-8000-000000000001';
BEGIN
 INSERT INTO public.comercios(id,nombre,propietario_id,estado_publicacion)
 VALUES(v_id,'Nuevo comercio de prueba',auth.uid(),'activo');
 IF (SELECT estado_publicacion FROM public.comercios WHERE id=v_id) <> 'pendiente' THEN
   RAISE EXCEPTION 'El alta de propietario no quedó pendiente';
 END IF;
 BEGIN
   UPDATE public.comercios SET estado_publicacion='activo' WHERE id=v_id;
   RAISE EXCEPTION 'El propietario pudo autoaprobarse';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 IF (SELECT estado_publicacion FROM public.comercios WHERE id=v_id) <> 'pendiente' THEN
   RAISE EXCEPTION 'El intento de autoaprobación alteró el estado';
 END IF;
 BEGIN
   PERFORM public.administrar_estado_comercio(v_id,'activo');
   RAISE EXCEPTION 'Un propietario pudo usar la RPC administrativa';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
RESET ROLE;

-- El comercio pendiente no debe ser visible para anon.
SET ROLE anon;
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM public.comercios WHERE nombre='Nuevo comercio de prueba') THEN
   RAISE EXCEPTION 'El comercio pendiente aparece en el catálogo público';
 END IF;
 IF (SELECT count(*) FROM public.comercios) <> 1 THEN
   RAISE EXCEPTION 'El catálogo público no conserva únicamente el comercio activo histórico';
 END IF;
END $$;
RESET ROLE;

-- Solo administración puede aprobar/rechazar y otros estados.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
SET ROLE authenticated;
DO $$
DECLARE v_id uuid := '20000000-0000-4000-8000-000000000001';
BEGIN
 PERFORM public.administrar_estado_comercio(v_id,'activo');
 IF (SELECT estado_publicacion FROM public.comercios WHERE id=v_id) <> 'activo' THEN
   RAISE EXCEPTION 'La administración no pudo aprobar el comercio';
 END IF;
 PERFORM public.administrar_estado_comercio(v_id,'rechazado');
 IF (SELECT estado_publicacion FROM public.comercios WHERE id=v_id) <> 'rechazado' THEN
   RAISE EXCEPTION 'La administración no pudo rechazar el comercio';
 END IF;
 PERFORM public.administrar_estado_comercio(v_id,'pendiente');
 PERFORM public.administrar_estado_comercio(v_id,'activo');
END $$;
RESET ROLE;

-- Tras aprobar, el comercio vuelve a ser público.
SET ROLE anon;
DO $$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM public.comercios WHERE nombre='Nuevo comercio de prueba') THEN
   RAISE EXCEPTION 'El comercio aprobado no aparece en el catálogo';
 END IF;
END $$;
RESET ROLE;

-- Pausar, suspender y rechazar deben ocultar el comercio.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
SET ROLE authenticated;
DO $$
DECLARE v_id uuid := '20000000-0000-4000-8000-000000000001';
BEGIN
 PERFORM public.administrar_estado_comercio(v_id,'pausado');
 PERFORM public.administrar_estado_comercio(v_id,'suspendido');
 PERFORM public.administrar_estado_comercio(v_id,'rechazado');
END $$;
RESET ROLE;
SET ROLE anon;
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM public.comercios WHERE nombre='Nuevo comercio de prueba') THEN
   RAISE EXCEPTION 'Un comercio rechazado sigue visible';
 END IF;
 IF EXISTS (SELECT 1 FROM public.productos p JOIN public.comercios c ON c.id=p.comercio_id WHERE c.estado_publicacion<>'activo') THEN
   RAISE EXCEPTION 'Hay productos de comercios no activos visibles';
 END IF;
END $$;
RESET ROLE;

DO $$ BEGIN RAISE NOTICE 'OK: moderación, preservación histórica, permisos y visibilidad pública'; END $$;
