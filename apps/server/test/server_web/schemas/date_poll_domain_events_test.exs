defmodule ServerWeb.Schemas.DatePollDomainEventsTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Cast
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"

  # A date poll closes once, by whichever comes first: its deadline, an
  # organizer closing it early, a pick, a set date or the event's cancel.
  # The bot sends the poll-closed notice for the deadline only, so the
  # payload says which.
  for reason <- ["deadline", "organizer", "pick", "set_date", "cancel"] do
    test "DatePollClosedData says the poll closed by #{reason}" do
      reason = unquote(reason)
      data = %{"event_id" => @event_id, "date_poll_id" => @date_poll_id, "reason" => reason}

      assert {:ok, %{reason: ^reason}} = cast(data, "DatePollClosedData")
    end
  end

  for {label, data, expected_reason} <- [
        {"without why it closed", %{}, :missing_field},
        {"closed by anything else", %{"reason" => "reschedule"}, :invalid_enum}
      ] do
    test "DatePollClosedData refuses a payload #{label}" do
      expected_reason = unquote(expected_reason)

      data =
        Map.merge(
          %{"event_id" => @event_id, "date_poll_id" => @date_poll_id},
          unquote(Macro.escape(data))
        )

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} = cast(data, "DatePollClosedData")
    end
  end

  # An organizer picks the date, or auto-accept does at the poll deadline,
  # no Person acting: the payload names the organizer or says there is none.
  for {label, person_id} <- [{"an organizer", @person_id}, {"no Person", nil}] do
    test "DateChosenData names the date option chosen, by #{label}" do
      person_id = unquote(person_id)

      data = %{
        "event_id" => @event_id,
        "date_poll_id" => @date_poll_id,
        "option_id" => @option_id,
        "person_id" => person_id
      }

      assert {:ok, %{option_id: @option_id, person_id: ^person_id}} =
               cast(data, "DateChosenData")
    end
  end

  # A consumer must not take a payload that leaves the Person out for a date
  # auto-accept chose: null says so, an absent field says nothing.
  for missing <- ["option_id", "person_id"] do
    test "DateChosenData refuses a payload without #{missing}" do
      missing = unquote(missing)
      expected_reason = :missing_field

      data =
        Map.delete(
          %{
            "event_id" => @event_id,
            "date_poll_id" => @date_poll_id,
            "option_id" => @option_id,
            "person_id" => @person_id
          },
          missing
        )

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} = cast(data, "DateChosenData")
    end
  end

  defp cast(data, schema_title) do
    spec = ApiSpec.spec()
    OpenApiSpex.cast_value(data, spec.components.schemas[schema_title], spec)
  end
end
