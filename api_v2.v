module main

import veb
import time
import pool
import shareds.types
import shareds.web_ctx
import shareds.conf_env
import shareds.instance
import shareds.rate_limit
import shareds.infradb_pg
import repository.rate_limit as rl
import repository.habor_mare as repo_habor_mare
import repository.tabua_mare as repo_tabua_mare

// APIController Controller da API endpoint base: /api/v2
pub struct APIControllerV2 {
	veb.Middleware[web_ctx.WsCtx]
	env             conf_env.EnvConfig
	trusted_proxies []string
mut:
	pool_conn &pool.ConnectionPool
	pg_holder &infradb_pg.PgHolder
}

// init_cors inicializa o middleware CORS para o APIController
fn (mut api APIControllerV2) init_cors() {
	api.use(veb.cors[web_ctx.WsCtx](veb.CorsOptions{
		origins:           ['*']
		allowed_methods:   [.get]
		allowed_headers:   ['Content-Type', 'Authorization', 'Host', 'Accept', 'Origin',
			'X-Requested-With', 'Connection', 'Content-Length', 'Cache-Control', 'sec-ch-ua-platform',
			'User-Agent', 'sec-ch-ua', 'sec-ch-ua-mobile', 'Sec-GPC', 'Accept-Language',
			'Sec-Fetch-Site', 'Sec-Fetch-Mode', 'Sec-Fetch-Dest', 'Referer', 'Accept-Encoding',
			'Cdn-Loop', 'Cf-Connecting-Ip', 'Cf-Ipcountry', 'Cf-Ray', 'Cf-Visitor', 'Cf-Warp-Tag-Id',
			'Priority', 'Sec-Ch-Ua', 'Sec-Ch-Ua-Mobile', 'Sec-Ch-Ua-Platform', 'Sec-Gpc',
			'X-Forwarded-For', 'X-Forwarded-Host', 'X-Forwarded-Proto', 'X-Real-IP']
		allow_credentials: true
	}))
}

// init_rate_limit aplica o middleware de rate-limit (por IP/api_key, minuto + mes)
// usando a conexao PostgreSQL (contadores e creditos persistidos).
fn (mut api APIControllerV2) init_rate_limit(env conf_env.EnvConfig, pg_holder &infradb_pg.PgHolder) {
	api.use(rate_limit.rate_limit_middleware(rate_limit.RateLimitOpts{
		env:       env
		pg_holder: pg_holder
	}))
}

// init_instance_header marca toda resposta com X-Tabuamare-Slot (slot=A|B do
// env TABUAMARE_SLOT). O Nginx de borda grava o valor no access log (campo
// slot=). Registrar antes do rate-limit para que 429/503 tambem o carreguem.
fn (mut api APIControllerV2) init_instance_header(env conf_env.EnvConfig) {
	api.use(instance.middleware(env.tabuamare_slot))
}

// list_states Lista todos os estados brasileiros
@['/states']
pub fn (mut api APIControllerV2) list_states(mut ctx web_ctx.WsCtx) veb.Result {
	// res := repo_habor_mare.list_states(mut api.pool_conn) or {
	// 	ctx.res.set_status(.bad_request)
	// 	return ctx.json(types.failure[string](400, 'error: ${err}'))
	// }

	// return ctx.json(types.success(res.data))

	states := ['al', 'ap', 'ba', 'ce', 'es', 'ma', 'pa', 'pb', 'pe', 'pi', 'pr', 'rj', 'rn', 'rs',
		'sc', 'se', 'sp']
	return ctx.json(types.ResultValues[string]{
		data:  states
		total: states.len
	})
}

// get_year_from_query Retorna o ano da query string ou o ano atual se não informado.
fn get_year_from_query(query map[string]string) !int {
	year := (query['year'] or {
		time.now().year.str()
	}).int()

	if year < 2024 {
		return error('error: Ano inválido.')
	}

	return year
}

// list_harbor_name_by_states Lista todos os nomes de portos de um estado específico
//'
@['/harbor_names/:state']
pub fn (mut api APIControllerV2) list_harbor_name_by_states(mut ctx web_ctx.WsCtx, state string) veb.Result {
	year := get_year_from_query(ctx.query) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	res := repo_habor_mare.list_harbor_name_by_states(mut api.pool_conn, state, year) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	return ctx.json(types.success(res.data))
}

// get_harbors_by_ids Retorna informações de um/mais portos específico pelo seu ID
//'
@['/harbors/:ids']
pub fn (mut api APIControllerV2) get_harbors_by_ids(mut ctx web_ctx.WsCtx, harbor_ids string) veb.Result {
	year := get_year_from_query(ctx.query) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	ids := types.StringRange(harbor_ids).list_string() or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}
	res := repo_habor_mare.get_harbor_by_ids(mut api.pool_conn, ids, year) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	return ctx.json(types.success(res.data))
}

// get_tabua_mare Retorna o tábua (tabela) da mare de um porto específico para um mês e dias específicos.
@['/tabua-mare/:harbor/:month/:days']
pub fn (mut api APIControllerV2) get_tabua_mare(mut ctx web_ctx.WsCtx, harbor_id string, month int, days string) veb.Result {
	year := get_year_from_query(ctx.query) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	result := repo_tabua_mare.get_tabua_mare_by_month_days(mut api.pool_conn, harbor_id, month,
		types.IntRangeArr(days).ints(), year) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	return ctx.json(types.success(result.data))
}

// get_tabua_mare Retorna o tábua (tabela) da mare do porto mais próximo dentro do mesmo estado baseado em sua localização. Em um mês e dias específicos.
@['/geo-tabua-mare/:lat_lng/:state/:month/:days']
pub fn (mut api APIControllerV2) get_nearested_tabua_mare(mut ctx web_ctx.WsCtx, lat_lng string, state string, month int, days string) veb.Result {
	geo_latlng := types.FloatArr(lat_lng).list_float()
	lat := geo_latlng[0] or { 0.0 }
	lng := geo_latlng[1] or { 0.0 }
	year := get_year_from_query(ctx.query) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	// TODO: Depois mover isso para dentro do método de get_tabua_mare_by_month_days
	nearest_harbor := repo_habor_mare.find_nearest_harbor_within_same_state_only_id(mut api.pool_conn,
		lat, lng, state, year) or {
		ctx.res.set_status(.not_found)
		return ctx.json(types.failure[string](404,
			'Nenhum porto encontrado perto das coordenadas fornecidas.'))
	}

	// TODO: CORRIGIR
	result := repo_tabua_mare.get_tabua_mare_by_month_days(mut api.pool_conn, nearest_harbor,
		month, types.IntRangeArr(days).ints(), year) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	response := types.success(result.data)
	return ctx.json(response)
}

// get_nearest_harbor retorna os dados do porto mais próximo com base nas coordenadas geográficas.
@['/nearested-harbor/:state/:lat_lng']
pub fn (mut api APIControllerV2) get_nearest_harbor_by_state(mut ctx web_ctx.WsCtx, state string, lat_lng string) veb.Result {
	geo_latlng := types.FloatArr(lat_lng).list_float()
	lat := geo_latlng[0] or { 0.0 }
	lng := geo_latlng[1] or { 0.0 }
	year := get_year_from_query(ctx.query) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	nearest_harbor := repo_habor_mare.find_nearest_harbor_within_same_state(mut api.pool_conn, lat,
		lng, state, year) or {
		ctx.res.set_status(.not_found)
		return ctx.json(types.failure[string](404,
			'Nenhum porto encontrado perto das coordenadas fornecidas.'))
	}

	return ctx.json(types.success([nearest_harbor]))
}

// get_nearest_harbor retorna os dados do porto mais próximo com base nas coordenadas geográficas.
@['/nearest-harbor-independent-state/:lat_lng']
pub fn (mut api APIControllerV2) get_nearest_harbor(mut ctx web_ctx.WsCtx, lat_lng string) veb.Result {
	geo_latlng := types.FloatArr(lat_lng).list_float()
	lat := geo_latlng[0] or { 0.0 }
	lng := geo_latlng[1] or { 0.0 }
	year := get_year_from_query(ctx.query) or {
		ctx.res.set_status(.bad_request)
		return ctx.json(types.failure[string](400, 'error: ${err}'))
	}

	nearest_harbor := repo_habor_mare.find_nearest_harbor(mut api.pool_conn, lat, lng, year) or {
		ctx.res.set_status(.not_found)
		return ctx.json(types.failure[string](404,
			'Nenhum porto encontrado perto das coordenadas fornecidas.'))
	}

	return ctx.json(types.success([nearest_harbor]))
}

// usage retorna a cota mensal restante para a api_key informada.
// Autenticacao via header Authorization: Bearer <key> ou X-Api-Key.
@['/usage'; get]
pub fn (mut api APIControllerV2) usage(mut ctx web_ctx.WsCtx) veb.Result {
	api_key := rate_limit.extract_api_key(mut ctx)
	if api_key == '' {
		ctx.res.set_status(.unauthorized)
		return ctx.json(types.failure[string](401, 'api_key ausente'))
	}
	if !api.pg_holder.available() {
		ctx.res.set_status(.service_unavailable)
		return ctx.json(types.failure[string](503, 'banco indisponivel'))
	}

	mut db := api.pg_holder.db()

	identity := rate_limit.resolve_api_key_identity(mut db, api_key) or {
		ctx.res.set_status(.service_unavailable)
		return ctx.json(types.failure[string](503, 'banco indisponivel'))
	}
	if !identity.found {
		ctx.res.set_status(.unauthorized)
		return ctx.json(types.failure[string](401, 'api_key invalida ou revogada'))
	}

	effective_plan := identity.plan
	bucket := identity.bucket
	limit_rpm, limit_monthly := rate_limit.plan_limits(api.env, effective_plan)

	used_rpm := rl.get_count(mut db, bucket, 'minute', rl.window_key_minute()) or { 0 }
	monthly := rl.get_current_month_usage(mut db, bucket, limit_monthly) or {
		rl.CreditCheck{
			used:      0
			remaining: limit_monthly
			lim:       limit_monthly
		}
	}

	return ctx.json(types.success([
		{
			'plan':              effective_plan
			'limit_rpm':         limit_rpm.str()
			'used_rpm':          used_rpm.str()
			'remaining_rpm':     if limit_rpm == 0 { '-1' } else { (limit_rpm - used_rpm).str() }
			'limit_monthly':     limit_monthly.str()
			'used_monthly':      monthly.used.str()
			'remaining_monthly': if limit_monthly == 0 { '-1' } else { monthly.remaining.str() }
		},
	]))
}
