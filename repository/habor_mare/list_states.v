module habor_mare

import pool
import time
import arrays
import entities
import shareds.types
import db.sqlite as db_provider

// list_States Lista apenas os estados
pub fn list_states(mut pool_conn pool.ConnectionPool) !types.ResultValues[string] {
	conn := pool_conn.get()!
	mut db := conn as db_provider.DB
	defer {
		pool_conn.put(conn) or { println(err.msg()) }
	}

	year := time.now().year
	states := sql db {
		select state from entities.DataMare where year == year
	}!
	distinct_states := arrays.distinct(states.map(it.state))

	return types.ResultValues[string]{
		data:  distinct_states
		total: distinct_states.len
	}
}
