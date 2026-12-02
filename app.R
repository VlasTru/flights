library(httr2)
library(dplyr)
library(DBI)
library(duckdb)
library(ggplot2)
library(plotly)
library(purrr)

db_path <- "C:/Users/Vlas/Documents/flights.duckdb"
token  <- Sys.getenv("TRAVELPAYOUTS_TOKEN")
token
routes <- tibble(origin = "EVN", destination = "IST")
months <- format(seq(lubridate::floor_date(Sys.Date(), "month"),
                     by = "month", length.out = 6), "%Y-%m")
polled_at <- Sys.time()

fetch <- function(origin, destination, month) {
  req <- request("https://api.travelpayouts.com/aviasales/v3/prices_for_dates") |>
    req_url_query(origin = origin, destination = destination, departure_at = month,
                  one_way = "true", direct = "false", unique = "false",
                  sorting = "price", currency = "usd", limit = 1000, page = 1,
                  token = token) |>
    req_retry(max_tries = 3) |>
    req_throttle(rate = 1)                       # 1 request per second
  resp <- req_perform(req)
  list(params = paste(origin, destination, month, sep = "|"),
       body   = resp_body_string(resp))
}

con <- dbConnect(duckdb(), dbdir = "md:flights")
on.exit(dbDisconnect(con, shutdown = TRUE))

jobs <- tidyr::expand_grid(routes, month = months)
results <- pmap(jobs, fetch)

for (r in results) {
  dbExecute(con, "INSERT INTO raw_responses VALUES (?, 'prices_for_dates', ?, ?)",
            params = list(polled_at, r$params, r$body))
  d <- jsonlite::fromJSON(r$body)$data
  if (length(d) == 0) next
  rows <- as_tibble(d) |>
    transmute(polled_at, origin, destination,
              departure_at = lubridate::ymd_hms(departure_at),
              airline, flight_number = as.character(flight_number),
              transfers, duration, price, currency = "USD")
  duckdb_register(con, "tmp", rows)
  dbExecute(con, "INSERT OR IGNORE INTO fares SELECT * FROM tmp")
  duckdb_unregister(con, "tmp")
}

res <- dbGetQuery(con, "SELECT * FROM fares")
print(res)
dbDisconnect(con)

