
with expected(signature) as (

    values

        (
            'private.validate_custom_field_value_mutation(uuid,uuid,uuid,jsonb)'
        ),

        (
            'private.build_custom_field_value_mutation_response(uuid,uuid,uuid,boolean,boolean)'
        ),

        (
            'public.upsert_custom_field_value(uuid,uuid,uuid,jsonb,text,text)'
        )

)

select

    e.signature,

    case

        when p.oid is null then 'MISSING'

        else 'EXISTS'

    end as status,

    pg_get_function_result(p.oid)
        as return_type,

    case p.provolatile

        when 's' then 'STABLE'

        when 'i' then 'IMMUTABLE'

        when 'v' then 'VOLATILE'

    end as volatility,

    p.prosecdef as security_definer,

    has_function_privilege(
        'authenticated',
        p.oid,
        'EXECUTE'
    ) as authenticated_access,

    has_function_privilege(
        'anon',
        p.oid,
        'EXECUTE'
    ) as anonymous_access

from expected e

left join pg_proc p

    on p.oid = to_regprocedure(e.signature)

order by e.signature;
