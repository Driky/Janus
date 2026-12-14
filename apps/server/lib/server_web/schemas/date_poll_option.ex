defmodule ServerWeb.Schemas.DatePollOption do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DatePollOption",
      description:
        "One date option of a date poll, a candidate start for the event, with its tally: what the counted ballots add up to for it, final once the poll is closed. Its duration and time zone are the poll's.",
      type: :object,
      properties: %{
        id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The date option's ID, by which a ballot answers it (voteOnDatePoll) and an organizer picks it (pickDate)."
        },
        starts_at: %Schema{
          type: :string,
          format: :"date-time",
          description:
            "The instant the event would start, in UTC (RFC 3339, with Z): the start its organizer stated on the wall clock of the poll's time zone."
        },
        yes_count: %Schema{
          type: :integer,
          minimum: 0,
          description: "How many counted ballots answer yes to this date option."
        },
        if_needed_count: %Schema{
          type: :integer,
          minimum: 0,
          description:
            "How many counted ballots answer if_needed to this date option. With yes_count, how many participants on the roster are available for it."
        }
      },
      required: [:id, :starts_at, :yes_count, :if_needed_count],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
