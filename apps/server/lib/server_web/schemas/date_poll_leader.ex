defmodule ServerWeb.Schemas.DatePollLeader do
  @moduledoc """
  What leads a date poll's tally: a `oneOf` of the variants below, keyed by
  their `kind` property, so each carries exactly what it has: one date
  option, the tied ones, or none.
  """

  @behaviour OpenApiSpex.Schema

  alias OpenApiSpex.{Discriminator, Schema}
  alias ServerWeb.Schemas.{DatePollClearLeader, DatePollNoLeader, DatePollTie}

  @title "DatePollLeader"
  @discriminator_property "kind"
  @variants %{
    "clear_leader" => DatePollClearLeader,
    "tie" => DatePollTie,
    "none" => DatePollNoLeader
  }

  # Built at runtime rather than with OpenApiSpex.schema/2: the variants'
  # titles come from their own schemas.
  @impl OpenApiSpex.Schema
  def schema do
    %Schema{
      title: @title,
      description:
        "What leads the poll's tally, by its counted ballots, told apart by `kind`: one date option ahead (clear_leader), several equal (tie), or none while nobody is available (none). A date option's rank is how many participants are available for it (yes or if needed), then how many answered yes. A closed poll's tally is final, frozen when it closed.",
      type: :object,
      oneOf: Map.values(@variants),
      discriminator: %Discriminator{
        propertyName: @discriminator_property,
        mapping:
          Map.new(@variants, fn {kind, variant} ->
            {kind, "#/components/schemas/#{variant.schema().title}"}
          end)
      }
    }
  end
end
