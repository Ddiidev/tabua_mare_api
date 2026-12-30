module main

import veb
import x.json2
import shareds.rate_limit
import shareds.types
import shareds.web_ctx

enum McpTool {
	listar_estados
	listar_portos
	consultar_portos
	buscar_porto_proximo
	buscar_porto_proximo_no_estado
	consultar_mares
	consultar_mares_por_coordenadas
	consultar_cota
}

enum McpField {
	estado
	porto
	portos
	latitude
	longitude
	ano
	mes
	dias
}

fn (tool McpTool) fields() []McpField {
	return match tool {
		.listar_estados, .consultar_cota { []McpField{} }
		.listar_portos { [.estado, .ano] }
		.consultar_portos { [.portos, .ano] }
		.buscar_porto_proximo { [.latitude, .longitude, .ano] }
		.buscar_porto_proximo_no_estado { [.estado, .latitude, .longitude, .ano] }
		.consultar_mares { [.porto, .mes, .dias, .ano] }
		.consultar_mares_por_coordenadas { [.estado, .latitude, .longitude, .mes, .dias, .ano] }
	}
}

fn (tool McpTool) description() string {
	return match tool {
		.listar_estados { 'Lista as UFs brasileiras disponíveis na API de marés.' }
		.listar_portos { 'Lista nomes e IDs dos portos de uma UF no ano solicitado.' }
		.consultar_portos { 'Retorna os dados dos portos pelos seus IDs.' }
		.buscar_porto_proximo { 'Localiza o porto mais próximo das coordenadas, em qualquer UF.' }
		.buscar_porto_proximo_no_estado {
			'Localiza o porto mais próximo das coordenadas dentro da UF informada.'
		}
		.consultar_mares {
			'Retorna horários e alturas de maré de um porto nos dias solicitados.'
		}
		.consultar_mares_por_coordenadas {
			'Retorna horários e alturas de maré do porto mais próximo dentro da UF informada.'
		}
		.consultar_cota { 'Consulta o plano e a cota da chave de API enviada no cabeçalho HTTP.' }
	}
}

fn mcp_tool_catalog() json2.Any {
	mut tools := []json2.Any{}
	$for tool in McpTool.values {
		mut properties := map[string]json2.Any{}
		mut required := []json2.Any{}
		for field in tool.value.fields() {
			properties[field.str()] = json2.Any(field.schema())
			if field != .ano {
				required << json2.Any(field.str())
			}
		}
		tools << json2.Any({
			'name':        json2.Any(tool.name)
			'description': json2.Any(tool.value.description())
			'inputSchema': json2.Any({
				'type':                 json2.Any('object')
				'properties':           json2.Any(properties)
				'required':             json2.Any(required)
				'additionalProperties': json2.Any(false)
			})
			'annotations': json2.Any({
				'readOnlyHint': json2.Any(true)
			})
		})
	}
	return json2.Any(tools)
}

fn (field McpField) schema() map[string]json2.Any {
	return match field {
		.estado {
			{
				'type':        json2.Any('string')
				'pattern':     json2.Any('^[A-Za-z]{2}$')
				'description': json2.Any('UF do porto, como PB.')
			}
		}
		.porto {
			mcp_harbor_schema()
		}
		.portos {
			{
				'type':     json2.Any('array')
				'minItems': json2.Any(1)
				'maxItems': json2.Any(100)
				'items':    json2.Any(mcp_harbor_schema())
			}
		}
		.dias {
			{
				'type':     json2.Any('array')
				'minItems': json2.Any(1)
				'maxItems': json2.Any(31)
				'items':    json2.Any(mcp_number_schema('integer', 1, 31))
			}
		}
		.ano {
			mut schema := mcp_number_schema('integer', 2024, 9999)
			schema['description'] = json2.Any('Ano da tábua. Se omitido, usa o ano atual.')
			schema
		}
		.mes { mcp_number_schema('integer', 1, 12) }
		.latitude { mcp_number_schema('number', -90, 90) }
		.longitude { mcp_number_schema('number', -180, 180) }
	}
}

fn mcp_harbor_schema() map[string]json2.Any {
	return {
		'type':        json2.Any('string')
		'pattern':     json2.Any('^[A-Za-z]{2}[0-9]{2}$')
		'description': json2.Any('ID do porto, como pb01.')
	}
}

fn mcp_number_schema(kind string, min int, max int) map[string]json2.Any {
	return {
		'type':    json2.Any(kind)
		'minimum': json2.Any(min)
		'maximum': json2.Any(max)
	}
}

fn mcp_call_tool(mut mcp McpController, mut ctx web_ctx.WsCtx, request McpRequest) veb.Result {
	name := mcp_string(request.params, 'name')
	tool := mcp_tool_by_name(name) or {
		return mcp_error(mut ctx, .ok, request.id, -32602, 'Ferramenta MCP desconhecida.')
	}
	input := request.params['arguments'] or { json2.Any(map[string]json2.Any{}) }
	if input !is map[string]json2.Any {
		return mcp_tool_result(mut ctx, request, 'arguments deve ser um objeto.', true)
	}
	args := tool.parse_arguments(input) or {
		return mcp_tool_result(mut ctx, request, err.msg(), true)
	}

	// Um contexto local captura a resposta REST. A identidade vem dos cabeçalhos
	// e do IP da requisição original. Cada ferramenta consome uma única chamada.
	mut api_ctx := web_ctx.WsCtx{}
	api_ctx.req = ctx.req
	if year := args['ano'] {
		api_ctx.query['year'] = year
	}
	if rate_limit.check_request(mut api_ctx, ctx.ip(), mcp.api.env, mcp.api.pg_holder) {
		mcp.run_api_tool(mut api_ctx, tool, args)
	}
	if retry_after := api_ctx.res.header.get(.retry_after) {
		ctx.res.header.set(.retry_after, retry_after)
	}
	return mcp_tool_result(mut ctx, request, api_ctx.res.body, api_ctx.res.status_code >= 400)
}

fn mcp_tool_by_name(name string) ?McpTool {
	$for tool in McpTool.values {
		if name == tool.name {
			return tool.value
		}
	}
	return none
}

fn mcp_tool_result(mut ctx web_ctx.WsCtx, request McpRequest, body string, is_error bool) veb.Result {
	mut result := {
		'content': json2.Any([
			json2.Any({
				'type': json2.Any('text')
				'text': json2.Any(body)
			}),
		])
		'isError': json2.Any(is_error)
	}
	// structuredContent passou a existir no protocolo de 2025-06-18. O texto
	// permanece disponível para clientes antigos e para erros de argumento.
	protocol := ctx.req.header.get_custom('MCP-Protocol-Version') or { '' }
	if request.modern || protocol in ['2025-11-25', '2025-06-18'] {
		if structured := json2.decode[map[string]json2.Any](body) {
			result['structuredContent'] = json2.Any(structured)
		}
	}
	return mcp_result(mut ctx, request, result)
}

fn (mut mcp McpController) run_api_tool(mut ctx web_ctx.WsCtx, tool McpTool, args map[string]string) {
	coordinates := '[${args['latitude']},${args['longitude']}]'
	month := args['mes'].int()
	match tool {
		.listar_estados { mcp.api.list_states(mut ctx) }
		.listar_portos { mcp.api.list_harbor_name_by_states(mut ctx, args['estado']) }
		.consultar_portos { mcp.api.get_harbors_by_ids(mut ctx, args['portos']) }
		.buscar_porto_proximo { mcp.api.get_nearest_harbor(mut ctx, coordinates) }
		.buscar_porto_proximo_no_estado {
			mcp.api.get_nearest_harbor_by_state(mut ctx, args['estado'], coordinates)
		}
		.consultar_mares { mcp.api.get_tabua_mare(mut ctx, args['porto'], month, args['dias']) }
		.consultar_mares_por_coordenadas {
			mcp.api.get_nearested_tabua_mare(mut ctx, coordinates, args['estado'], month, args['dias'])
		}
		.consultar_cota { mcp.api.usage(mut ctx) }
	}
}

fn (tool McpTool) parse_arguments(input map[string]json2.Any) !map[string]string {
	fields := tool.fields()
	mut result := map[string]string{}
	for field in fields {
		name := field.str()
		value := input[name] or {
			if field == .ano {
				continue
			}
			return error('Informe o argumento ${name}.')
		}
		result[name] = mcp_parse_field(field, value) or {
			return error('Argumento ${name} inválido: ${err.msg()}')
		}
	}
	if input.len != result.len {
		return error('A ferramenta recebeu argumentos desconhecidos.')
	}
	return result
}

fn mcp_parse_field(field McpField, value json2.Any) !string {
	match field {
		.estado {
			if value is string && value.len == 2 && value[0].is_letter() && value[1].is_letter() {
				return value.to_lower()
			}
			return error('esperada uma UF com duas letras.')
		}
		.porto { return mcp_parse_harbor(value) }
		.portos, .dias {
			max := if field == .portos { 100 } else { 31 }
			if value !is []json2.Any {
				return error('esperada uma lista de 1 a ${max} itens.')
			}
			values := value.as_array()
			if values.len < 1 || values.len > max {
				return error('esperada uma lista de 1 a ${max} itens.')
			}
			mut items := []string{cap: values.len}
			for item in values {
				parsed := if field == .portos {
					mcp_parse_harbor(item)!
				} else {
					mcp_parse_number(item, 1, 31, true)!
				}
				items << parsed
			}
			return '[${items.join(',')}]'
		}
		.ano { return mcp_parse_number(value, 2024, 9999, true) }
		.mes { return mcp_parse_number(value, 1, 12, true) }
		.latitude { return mcp_parse_number(value, -90, 90, false) }
		.longitude { return mcp_parse_number(value, -180, 180, false) }
	}
}

fn mcp_parse_harbor(value json2.Any) !string {
	if value !is string || value.len != 4 {
		return error('esperado um ID de porto como pb01.')
	}
	ids := types.StringRange('[${value}]').list_string()!
	return ids[0].to_lower()
}

fn mcp_parse_number(value json2.Any, min int, max int, integer bool) !string {
	number := match value {
		int, i64, u64, f64 { value.f64() }
		else { return error('esperado um número.') }
	}
	if number < min || number > max {
		return error('esperado um número de ${min} a ${max}.')
	}
	if integer {
		if f64(int(number)) != number {
			return error('esperado um número inteiro.')
		}
		return int(number).str()
	}
	return number.str()
}
