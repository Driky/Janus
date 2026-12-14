defmodule ServerWeb.Schemas.DatePollDomainEventsTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Cast
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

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

  defp cast(data, schema_title) do
    spec = ApiSpec.spec()
    OpenApiSpex.cast_value(data, spec.components.schemas[schema_title], spec)
  end
end
