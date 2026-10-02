-- SAC.AAMMNNN: continuous per-company counter, assigned inside the ticket INSERT.
-- Billing authorization belongs to ticket access policies, not to a different
-- protocol-only gate that allowed the browser to silently save timestamp numbers.
LOCK TABLE public.tickets, public.ticket_sequences IN SHARE ROW EXCLUSIVE MODE;

DO $$
DECLARE
  company uuid;
  broken record;
  counter integer;
  corrected text;
BEGIN
  FOR company IN SELECT DISTINCT tenant_id FROM public.tickets LOOP
    SELECT greatest(
      coalesce((SELECT max(CASE
        WHEN protocol ~ '^SAC[.][0-9]{4}[0-9]{3,}$' THEN substring(protocol FROM 9)::integer
        WHEN protocol ~ '^SAC[.][0-9]{4}[.][0-9]{3}$' THEN substring(protocol FROM 10)::integer
      END) FROM public.tickets WHERE tenant_id=company),0),
      coalesce((SELECT max(last_value) FROM public.ticket_sequences WHERE tenant_id=company),0)
    ) INTO counter;

    -- Repair only confirmed Date.now() fallbacks, in original opening order.
    -- Historical imported protocols retain their original references.
    FOR broken IN SELECT id, protocol, created_at FROM public.tickets
      WHERE tenant_id=company AND protocol ~ '^SAC[.][0-9]{4}[.][0-9]{6}$'
      AND mod(floor(extract(epoch FROM created_at)*1000)::bigint
        -right(protocol,6)::bigint+1000000,1000000) BETWEEN 0 AND 10000
      ORDER BY created_at,id
    LOOP
      LOOP
        counter := counter+1;
        corrected := 'SAC.' || to_char(broken.created_at AT TIME ZONE 'America/Sao_Paulo','YYMM')
          || lpad(counter::text,greatest(3,length(counter::text)),'0');
        EXIT WHEN NOT EXISTS(SELECT 1 FROM public.tickets WHERE protocol=corrected);
      END LOOP;
      UPDATE public.tickets SET protocol=corrected WHERE id=broken.id;
      UPDATE public.technical_cases SET subprotocol=corrected || substring(subprotocol FROM length(broken.protocol)+1)
        WHERE ticket_id=broken.id AND left(subprotocol,length(broken.protocol)+1)=broken.protocol || '-';
      UPDATE public.logistics_cases SET subprotocol=corrected || substring(subprotocol FROM length(broken.protocol)+1)
        WHERE ticket_id=broken.id AND left(subprotocol,length(broken.protocol)+1)=broken.protocol || '-';
      UPDATE public.factory_followups SET protocol_reference=corrected
        WHERE tenant_id=company AND protocol_reference=broken.protocol;
      INSERT INTO public.audit_logs(tenant_id,action,entity,entity_id,details)
      VALUES(company,'PROTOCOL_CORRECTED','TICKET',broken.id,
        jsonb_build_object('old_protocol',broken.protocol,'new_protocol',corrected,
          'reason','Reparo de fallback Date.now(); sequência contínua SAC.AAMMNNN',
          'migration','sac_protocol_generation_and_timestamp_repair'));
      INSERT INTO public.ticket_sequences(tenant_id,year_month,last_value)
      VALUES(company,substring(corrected FROM 5 FOR 4),counter)
      ON CONFLICT(tenant_id,year_month) DO UPDATE
        SET last_value=greatest(public.ticket_sequences.last_value,excluded.last_value);
    END LOOP;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.generate_ticket_protocol(p_tenant_id uuid)
RETURNS varchar LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public SET row_security=off AS $$
DECLARE
  company uuid := public.user_tenant_id();
  ym text := to_char(now() AT TIME ZONE 'America/Sao_Paulo','YYMM');
  existing integer;
  saved integer;
  next_value integer;
  candidate text;
BEGIN
  IF auth.uid() IS NULL OR company IS NULL OR p_tenant_id IS DISTINCT FROM company
    OR public.user_role_code() NOT IN ('SUPERADMIN','ADMIN_EMPRESA','DIRETORIA','RESPONSAVEL_TECNICA','TECNICO','SAC') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Empresa ou perfil não autorizado para abrir chamados.';
  END IF;
  -- Global lock also protects the existing globally unique protocol constraint.
  PERFORM pg_advisory_xact_lock(hashtextextended('sacproh:ticket-protocol',0));
  PERFORM pg_advisory_xact_lock(hashtextextended(company::text || ':ticket-protocol',0));
  SELECT coalesce(max(CASE
    WHEN protocol ~ '^SAC[.][0-9]{4}[0-9]{3,}$' THEN substring(protocol FROM 9)::integer
    WHEN protocol ~ '^SAC[.][0-9]{4}[.][0-9]{3}$' THEN substring(protocol FROM 10)::integer
  END),0) INTO existing FROM public.tickets WHERE tenant_id=company;
  SELECT coalesce(max(last_value),0) INTO saved FROM public.ticket_sequences WHERE tenant_id=company;
  next_value := greatest(existing,saved);
  LOOP
    next_value := next_value+1;
    candidate := 'SAC.' || ym || lpad(next_value::text,greatest(3,length(next_value::text)),'0');
    EXIT WHEN NOT EXISTS(SELECT 1 FROM public.tickets WHERE protocol=candidate);
  END LOOP;
  INSERT INTO public.ticket_sequences(tenant_id,year_month,last_value)
  VALUES(company,ym,next_value)
  ON CONFLICT(tenant_id,year_month) DO UPDATE
    SET last_value=greatest(public.ticket_sequences.last_value,excluded.last_value);
  RETURN candidate;
END $$;
REVOKE ALL ON FUNCTION public.generate_ticket_protocol(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.generate_ticket_protocol(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.assign_ticket_protocol()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,public AS $$
BEGIN
  IF nullif(btrim(NEW.protocol),'') IS NULL OR NEW.protocol ~ '^SAC[.][0-9]{4}[.][0-9]{6}$' THEN
    -- Also protects cached versions of the old frontend submitting timestamps.
    NEW.protocol := public.generate_ticket_protocol(NEW.tenant_id);
  ELSIF NEW.protocol !~ '^SAC[.][0-9]{4}[0-9]{3,}$'
    AND NEW.protocol !~ '^SAC[.][0-9]{4}[.][0-9]{3}$' THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Protocolo inválido. Use o padrão SAC.AAMMNNN.';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.assign_ticket_protocol() FROM PUBLIC,anon;
CREATE TRIGGER tickets_assign_protocol BEFORE INSERT ON public.tickets
FOR EACH ROW EXECUTE FUNCTION public.assign_ticket_protocol();
