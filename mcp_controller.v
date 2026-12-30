module main

import encoding.base64
import net.http
import veb
import x.json2
import shareds.instance
import shareds.web_ctx

const mcp_host = 'mcp.tabuamare.api.br'
const mcp_modern_version = '2026-07-28'
const mcp_versions = [mcp_modern_version, '2025-11-25', '2025-06-18', '2025-03-26']

struct McpController {
	veb.Middleware[web_ctx.WsCtx]
	trusted_proxies []string
mut:
	api &APIControllerV2
}

struct McpRequest {
	id     json2.Any = json2.null
	method string
	params map[string]json2.Any
	modern bool
}

fn (mut mcp McpController) init_instance_header() {
	mcp.use(instance.middleware(mcp.api.env.tabuamare_slot))
}

@['/'; post]
pub fn (mut mcp McpController) post_message(mut ctx web_ctx.WsCtx) veb.Result {
	if !mcp_prepare_response(mut ctx) {
		return ctx.send_response_to_client('', '')
	}
	content_type := ctx.req.header.get(.content_type) or { '' }
	if content_type.all_before(';').trim_space().to_lower() != 'application/json' {
		return mcp_error(mut ctx, .unsupported_media_type, json2.null, -32600, 'Use Content-Type: application/json.')
	}
	if ctx.req.data.len > 32 * 1024 {
		return mcp_error(mut ctx, .request_entity_too_large, json2.null, -32600, 'Mensagem MCP muito grande.')
	}

	message := json2.decode[json2.Any](ctx.req.data) or {
		return mcp_error(mut ctx, .bad_request, json2.null, -32700, 'JSON inválido.')
	}
	if message !is map[string]json2.Any {
		return mcp_error(mut ctx, .bad_request, json2.null, -32600, 'Esperado um objeto JSON-RPC.')
	}
	version := mcp_string(message, 'jsonrpc')
	method := mcp_string(message, 'method')
	id := message['id'] or { json2.null }
	has_id := 'id' in message
	if version != '2.0' || method == '' || (has_id && !mcp_valid_id(id)) {
		return mcp_error(mut ctx, .bad_request, json2.null, -32600, 'Requisição JSON-RPC inválida.')
	}
	params_value := message['params'] or { json2.Any(map[string]json2.Any{}) }
	if params_value !is map[string]json2.Any {
		return mcp_error(mut ctx, .bad_request, id, -32602, 'params deve ser um objeto.')
	}
	params := params_value.as_map()

	if !has_id {
		if !method.starts_with('notifications/') {
			return mcp_error(mut ctx, .bad_request, json2.null, -32600, 'A requisição precisa de um id.')
		}
		ctx.res.set_status(.accepted)
		return ctx.send_response_to_client('', '')
	}

	protocol_header := ctx.req.header.get_custom('MCP-Protocol-Version') or { '' }
	meta_value := params['_meta'] or { json2.null }
	body_protocol := mcp_string(meta_value.as_map(), 'io.modelcontextprotocol/protocolVersion')
	modern := method == 'server/discover' || body_protocol != ''
		|| (protocol_header != '' && protocol_header !in mcp_versions[1..])
	if modern {
		if protocol_header == '' || protocol_header != body_protocol {
			return mcp_error(mut ctx, .bad_request, id, -32020, 'MCP-Protocol-Version não corresponde a _meta.')
		}
		if protocol_header != mcp_modern_version {
			return mcp_error(mut ctx, .bad_request, id, -32022, 'Versão MCP não suportada.',
				data: {
					'supported': json2.Any(mcp_versions.map(json2.Any(it)))
					'requested': json2.Any(protocol_header)
				}
			)
		}
		request_method := ctx.req.header.get_custom('Mcp-Method') or { '' }
		encoded_name := ctx.req.header.get_custom('Mcp-Name') or { '' }
		name := if encoded_name.len >= 11 && encoded_name.starts_with('=?base64?')
			&& encoded_name.ends_with('?=') {
			base64.decode_str(encoded_name[9..encoded_name.len - 2])
		} else {
			encoded_name
		}
		if request_method != method || (method == 'tools/call'
			&& (encoded_name == '' || name != mcp_string(params, 'name'))) {
			return mcp_error(mut ctx, .bad_request, id, -32020, 'Mcp-Method ou Mcp-Name não corresponde ao corpo.')
		}
	}
	return mcp_handle_message(mut mcp, mut ctx, McpRequest{
		id:     id
		method: method
		params: params
		modern: modern
	})
}

@['/'; get; delete; head; options; put; patch]
pub fn (mcp &McpController) unsupported_method(mut ctx web_ctx.WsCtx) veb.Result {
	if mcp_prepare_response(mut ctx) {
		ctx.res.set_status(.method_not_allowed)
		ctx.res.header.set(.allow, 'POST')
	}
	return ctx.send_response_to_client('', '')
}

fn mcp_prepare_response(mut ctx web_ctx.WsCtx) bool {
	ctx.res.header.set(.cache_control, 'no-store')
	if origin := ctx.req.header.get(.origin) {
		if origin !in ['https://mcp.tabuamare.api.br', 'https://tabuamare.api.br'] {
			ctx.res.set_status(.forbidden)
			return false
		}
	}
	return true
}

fn mcp_valid_id(id json2.Any) bool {
	return match id {
		string, int, i64, u64, f64 { true }
		else { false }
	}
}

fn mcp_string(values map[string]json2.Any, key string) string {
	value := values[key] or { return '' }
	return if value is string { value } else { '' }
}

fn mcp_handle_message(mut mcp McpController, mut ctx web_ctx.WsCtx, request McpRequest) veb.Result {
	capabilities := json2.Any({
		'tools': json2.Any(map[string]json2.Any{})
	})
	match request.method {
		'initialize' {
			if !request.modern {
				requested := mcp_string(request.params, 'protocolVersion')
				if requested == '' {
					return mcp_error(mut ctx, .bad_request, request.id, -32602, 'Informe params.protocolVersion.')
				}
				version := if requested in mcp_versions[1..] { requested } else { mcp_versions[1] }
				return mcp_result(mut ctx, request, {
					'protocolVersion': json2.Any(version)
					'capabilities':    capabilities
					'serverInfo':      mcp_info()
				})
			}
		}
		'server/discover' {
			return mcp_result(mut ctx, request, {
				'supportedVersions': json2.Any(mcp_versions.map(json2.Any(it)))
				'capabilities':      capabilities
			})
		}
		'ping' {
			return mcp_result(mut ctx, request, map[string]json2.Any{})
		}
		'tools/list' {
			return mcp_result(mut ctx, request, {
				'tools': mcp_tool_catalog()
			})
		}
		'tools/call' {
			return mcp_call_tool(mut mcp, mut ctx, request)
		}
		else {}
	}
	status := if request.modern { http.Status.not_found } else { http.Status.ok }
	return mcp_error(mut ctx, status, request.id, -32601, 'Método MCP desconhecido.')
}

fn mcp_info() json2.Any {
	return json2.Any({
		'name':    json2.Any('tabua-mare')
		'title':   json2.Any('Tábua de Maré')
		'version': json2.Any('1.0.0')
	})
}

fn mcp_result(mut ctx web_ctx.WsCtx, request McpRequest, fields map[string]json2.Any) veb.Result {
	mut result := fields.clone()
	if request.modern {
		result['_meta'] = json2.Any({
			'io.modelcontextprotocol/serverInfo': mcp_info()
		})
		if request.method in ['server/discover', 'tools/list', 'tools/call'] {
			result['resultType'] = json2.Any('complete')
		}
		if request.method in ['server/discover', 'tools/list'] {
			result['ttlMs'] = json2.Any(300000)
			result['cacheScope'] = json2.Any('public')
		}
	}
	return mcp_json(mut ctx, {
		'jsonrpc': json2.Any('2.0')
		'id':      request.id
		'result':  json2.Any(result)
	})
}

@[params]
struct McpErrorOptions {
	data ?map[string]json2.Any
}

fn mcp_error(mut ctx web_ctx.WsCtx, status http.Status, id json2.Any, code int, message string, options McpErrorOptions) veb.Result {
	ctx.res.set_status(status)
	mut err := {
		'code':    json2.Any(code)
		'message': json2.Any(message)
	}
	if data := options.data {
		err['data'] = json2.Any(data)
	}
	return mcp_json(mut ctx, {
		'jsonrpc': json2.Any('2.0')
		'id':      id
		'error':   json2.Any(err)
	})
}

fn mcp_json(mut ctx web_ctx.WsCtx, response map[string]json2.Any) veb.Result {
	return ctx.send_response_to_client('application/json', json2.encode(response))
}
