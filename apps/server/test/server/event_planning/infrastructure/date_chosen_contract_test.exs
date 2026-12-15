defmodule Server.EventPlanning.Infrastructure.DateChosenContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.DateChosen
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"
  @option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's DateChosenData, the IDs of the
  # event, its poll, the date option chosen and the organizer who picked it.
  test "maps DateChosen to a payload the spec's DateChosenData takes" do
    date_chosen = %DateChosen{
      event_id: EventId.new!(@event_id),
      date_poll_id: DatePollId.new!(@date_poll_id),
      option_id: DateOptionId.new!(@option_id),
      person_id: PersonId.new!(@person_id)
    }

    expected_type = "DateChosen"

    expected_payload = %{
      "event_id" => @event_id,
      "date_poll_id" => @date_poll_id,
      "option_id" => @option_id,
      "person_id" => @person_id
    }

    expected_cast = %{
      event_id: @event_id,
      date_poll_id: @date_poll_id,
      option_id: @option_id,
      person_id: @person_id
    }

    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/DateChosenData"}

    payload = date_chosen |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(date_chosen), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload, {:ok, expected_cast}}
  end

  # The clear leader of a poll is auto-accepted at its deadline: nobody
  # acted.
  test "maps a DateChosen that names no Person to a null person_id, which the spec's DateChosenData takes" do
    date_chosen = %DateChosen{
      event_id: EventId.new!(@event_id),
      date_poll_id: DatePollId.new!(@date_poll_id),
      option_id: DateOptionId.new!(@option_id),
      person_id: nil
    }

    data_schema = %Reference{"$ref": "#/components/schemas/DateChosenData"}

    payload = date_chosen |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert %{"person_id" => nil} = payload

    assert {:ok, %{person_id: nil}} =
             OpenApiSpex.cast_value(payload, data_schema, ApiSpec.spec())
  end
end
