-- 0032 · Reinicio de empresa: también vacía las tablas hijas que no llevan empresa_id
-- (p. ej. conciliaciones_items), que antes bloqueaban borrar conciliaciones y cuentas.

create or replace function public.plataforma_reiniciar(p_empresa bigint, p_confirmar text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_slug text; v_quedan text[]; v_hijas text[]; v_t text; v_n int; v_res jsonb := '{}'; v_avance boolean; v_vuelta int := 0;
  v_fk record;
  v_guardar text[] := array['empresas', 'usuarios', 'almacenes', 'cuentas_contables', 'ncf_secuencias',
                            'ecf_config', 'ecf_certificados', 'plataforma_admins'];
begin
  if not es_plataforma() then raise exception 'Solo el superusuario reinicia una empresa'; end if;
  select slug into v_slug from empresas where id = p_empresa;
  if v_slug is null then raise exception 'La empresa no existe'; end if;
  if p_confirmar is distinct from v_slug then raise exception 'Escriba el código de la empresa (%) para confirmar', v_slug; end if;

  select array_agg(c.table_name::text order by c.table_name) into v_quedan
    from information_schema.columns c join information_schema.tables t
      on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
   where c.table_schema = 'public' and c.column_name = 'empresa_id' and c.table_name <> all (v_guardar);

  -- Tablas sin empresa_id que apuntan a una de las que se vacían (se borran por su padre).
  select coalesce(array_agg(distinct cl.relname::text), '{}') into v_hijas
    from pg_constraint k
    join pg_class cl on cl.oid = k.conrelid join pg_namespace n on n.oid = cl.relnamespace
    join pg_class rf on rf.oid = k.confrelid
   where k.contype = 'f' and n.nspname = 'public' and rf.relname = any(v_quedan)
     and cl.relname <> all (v_quedan) and cl.relname <> all (v_guardar);

  set constraints all immediate;   -- lo diferido de esta transacción se resuelve antes
  foreach v_t in array v_quedan || v_hijas loop
    execute format('alter table public.%I disable trigger user', v_t);
  end loop;

  while cardinality(v_quedan) > 0 loop
    v_vuelta := v_vuelta + 1;
    if v_vuelta > 60 then raise exception 'No se pudo vaciar: %', array_to_string(v_quedan, ', '); end if;
    v_avance := false;
    foreach v_t in array v_quedan loop
      begin
        -- Primero las hijas sin empresa_id que apuntan a esta tabla
        for v_fk in
          select cl.relname as hija, a.attname as columna, ra.attname as ref
            from pg_constraint k
            join pg_class cl on cl.oid = k.conrelid join pg_namespace n on n.oid = cl.relnamespace
            join pg_class rf on rf.oid = k.confrelid
            join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
            join pg_attribute ra on ra.attrelid = k.confrelid and ra.attnum = k.confkey[1]
           where k.contype = 'f' and n.nspname = 'public' and rf.relname = v_t and cl.relname = any(v_hijas)
        loop
          execute format('delete from public.%I where %I in (select %I from public.%I where empresa_id = $1)',
                         v_fk.hija, v_fk.columna, v_fk.ref, v_t) using p_empresa;
          get diagnostics v_n = row_count;
          if v_n > 0 then v_res := v_res || jsonb_build_object(v_fk.hija, coalesce((v_res ->> v_fk.hija)::int, 0) + v_n); end if;
        end loop;

        execute format('delete from public.%I where empresa_id = $1', v_t) using p_empresa;
        get diagnostics v_n = row_count;
        v_res := v_res || jsonb_build_object(v_t, coalesce((v_res ->> v_t)::int, 0) + v_n);
        v_quedan := array_remove(v_quedan, v_t);
        v_avance := true;
      exception when foreign_key_violation then
        null;   -- otra tabla todavía la usa: en la próxima vuelta
      end;
    end loop;
    if not v_avance then
      -- Referencias cruzadas (p. ej. conduce ↔ factura): se sueltan las que admiten vacío.
      for v_fk in
        select cl.relname as tabla, a.attname as columna
          from pg_constraint k
          join pg_class cl on cl.oid = k.conrelid join pg_namespace n on n.oid = cl.relnamespace
          join pg_class rf on rf.oid = k.confrelid
          join pg_attribute a on a.attrelid = k.conrelid and a.attnum = any(k.conkey)
         where k.contype = 'f' and n.nspname = 'public' and cl.relname = any(v_quedan) and rf.relname = any(v_quedan)
           and not a.attnotnull
      loop
        begin
          execute format('update public.%I set %I = null where empresa_id = $1 and %I is not null', v_fk.tabla, v_fk.columna, v_fk.columna)
            using p_empresa;
        exception when others then null;
        end;
      end loop;
    end if;
  end loop;

  foreach v_t in array (select array_agg(c.table_name::text)
                          from information_schema.columns c join information_schema.tables t
                            on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
                         where c.table_schema = 'public' and c.column_name = 'empresa_id' and c.table_name <> all (v_guardar))
                       || v_hijas loop
    execute format('alter table public.%I enable trigger user', v_t);
  end loop;

  return jsonb_strip_nulls(v_res);
end $$;

revoke all on function public.plataforma_reiniciar(bigint, text) from public, anon;
grant execute on function public.plataforma_reiniciar(bigint, text) to authenticated;
