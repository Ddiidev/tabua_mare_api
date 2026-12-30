module main

import x.json2

fn test_mcp_port_list_preserves_ids() {
	input := json2.decode[map[string]json2.Any]('{"portos":["PB01","pe02"],"ano":2027}')!
	args := McpTool.consultar_portos.parse_arguments(input)!
	assert args['portos'] == '[pb01,pe02]'
	assert args['ano'] == '2027'
}

fn test_mcp_tide_arguments_preserve_selected_days() {
	input := json2.decode[map[string]json2.Any]('{"porto":"pb01","mes":1,"dias":[1,3,31]}')!
	args := McpTool.consultar_mares.parse_arguments(input)!
	assert args['porto'] == 'pb01'
	assert args['mes'] == '1'
	assert args['dias'] == '[1,3,31]'
}
