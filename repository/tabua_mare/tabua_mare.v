module tabua_mare

import time
import pool
import entities
import shareds.types
import db.sqlite as db_provider
import repository.tabua_mare.dto

// get_tabua_mare_by_month_days Retorna os dados da tábua de maré de um determinado porto, mês e dias
pub fn get_tabua_mare_by_month_days(mut pool_conn pool.ConnectionPool, harbor_id string, month int, days []int) !types.ResultValues[dto.DTOTabuaMare] {
	conn := pool_conn.get()!
	db := conn as db_provider.DB
	defer {
		pool_conn.put(conn) or { println(err.msg()) }
	}

	year := time.now().year

	harbor := sql db {
		select from entities.DataMareWithoutFK where id_harbor_state == harbor_id && year == year
	}!

	if harbor.len == 0 {
		return error('Nenhum dado de porto encontrado para o ID especificado')
	}

	harbor_db_id := harbor[0].id
	month_data := sql db {
		select id, month, month_name from entities.MonthDataWithoutFK where data_mare_id == harbor_db_id && month == month
	}!

	if month_data.len == 0 {
		return error('Nenhum dado mensal encontrado para o porto e mês especificados')
	}

	month_db_id := month_data[0].id
	days_data := sql db {
		select id, day, weekday_name from entities.DayDataWithoutFK where month_data_id == month_db_id && day in days order by day
	}!

	day_ids := days_data.map(it.id)
	hours_from_days := sql db {
		select day_data_id, hour, level from entities.HourData where day_data_id in day_ids
	}!

	mut days_data_with_hours := []dto.DTODayData{}
	for curr_day in days_data {
		days_data_with_hours << dto.DTODayData{
			day:          curr_day.day
			weekday_name: curr_day.weekday_name
			hours:        hours_from_days.filter(it.day_data_id == curr_day.id).map(dto.DTOHourData{
				hour:  it.hour
				level: it.level
			})
		}
	}

	result := dto.DTOTabuaMare{
		id:                          harbor[0].id_harbor_state
		year:                        harbor[0].year
		card:                        harbor[0].card
		harbor_name:                 harbor[0].harbor_name
		state:                       harbor[0].state
		timezone:                    harbor[0].timezone
		data_collection_institution: harbor[0].data_collection_institution
		mean_level:                  harbor[0].mean_level
		months:                      [
			dto.DTOMonthData{
				month:      month_data[0].month
				month_name: month_data[0].month_name
				days:       days_data_with_hours
			},
		]
	}

	return types.ResultValues[dto.DTOTabuaMare]{
		data:  [result]
		total: 1
	}
}
