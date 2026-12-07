Flights is an R app that polls Travelpayouts (Aviasales) to get recently queried fares. The data returned by Travelpayouts is stored in MotherDuck and visualized as a MotherDuck Dive to show price trends over time: how a price for the same flight is chaging closer to the departure date. Change the following values to the airports of your choice or add a new tibble:

routes <- tibble(origin = "EVN", destination = "IST")
