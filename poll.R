library(httr2)
library(dplyr)
library(purrr)
library(DBI)
library(duckdb)

token <- Sys.getenv("TRAVELPAYOUTS_TOKEN")
if (!nzchar(token)) stop("TRAVELPAYOUTS_TOKEN is not set")
if (!nzchar(Sys.getenv("MOTHERDUCK_TOKEN"))) stop("MOTHERDUCK_TOKEN is not set")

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
    req_throttle(rate = 1)
  resp <- req_perform(req)
  list(params = paste(origin, destination, month, sep = "|"),
       body   = resp_body_string(resp))
}

con <- dbConnect(duckdb(shared_home = FALSE), dbdir = "md:flights")

dbExecute(con, "
  CREATE TABLE IF NOT EXISTS raw_responses (
    polled_at TIMESTAMPTZ NOT NULL,
    endpoint  VARCHAR,
    params    VARCHAR,
    body      JSON
  )")

dbExecute(con, "
  CREATE TABLE IF NOT EXISTS fares (
    polled_at     TIMESTAMPTZ NOT NULL,
    origin        VARCHAR,
    destination   VARCHAR,
    departure_at  TIMESTAMPTZ,
    airline       VARCHAR,
    flight_number VARCHAR,
    transfers     INTEGER,
    duration      INTEGER,
    price         DOUBLE,
    currency      VARCHAR
  )")

jobs <- tidyr::expand_grid(routes, month = months)
results <- pmap(jobs, fetch)

n_rows <- 0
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
  dbExecute(con, "INSERT INTO fares BY NAME SELECT DISTINCT * FROM tmp")
  duckdb_unregister(con, "tmp")
  n_rows <- n_rows + nrow(rows)
}

message("Polled at ", polled_at, ": ", n_rows, " fare rows from ", length(results), " requests")
dbDisconnect(con, shutdown = TRUE)
