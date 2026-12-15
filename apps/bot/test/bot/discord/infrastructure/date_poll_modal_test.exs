defmodule Bot.Discord.Infrastructure.DatePollModalTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Infrastructure.DatePollModal

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # A checkbox group only goes in a Label (component type 18), so every
  # field is one, a text input (type 4) or the checkbox group (type 22)
  # inside it.
  test "opens the form as a modal under its custom ID, every field a Label wrapping its component" do
    response = @event_id |> DatePollForm.form(%{}) |> DatePollModal.response()

    assert {response.type, response.data.custom_id, response.data.title,
            Enum.map(response.data.components, &{&1.type, &1.label, &1.component.type})} ==
             {9, "open_date_poll:#{@event_id}", "Open date poll",
              [
                {18, "Options", 4},
                {18, "Duration", 4},
                {18, "Time zone", 4},
                {18, "Deadline", 4},
                {18, "Poll settings", 22}
              ]}
  end

  # The label is the Label's: a text input inside one carries none.
  test "draws a field typed in as a required text input, with its bounds, example and prefill" do
    prefill = %{start: "2026-12-12 19:00"}

    %{data: %{components: [options | _more]}} =
      @event_id |> DatePollForm.form(prefill) |> DatePollModal.response()

    assert options == %{
             type: 18,
             label: "Options",
             description: "2 to 25 starts, one a line, as YYYY-MM-DD HH:MM on a 24-hour clock.",
             component: %{
               type: 4,
               custom_id: "options",
               style: 2,
               required: true,
               min_length: 16,
               max_length: 1000,
               placeholder: "2027-03-14 19:30\n2027-03-20 14:00",
               value: "2026-12-12 19:00"
             }
           }
  end

  # Discord may refuse an empty value: a field with no prefill has none.
  test "leaves the value out of a text input with no prefill" do
    %{data: %{components: components}} =
      @event_id |> DatePollForm.form(%{}) |> DatePollModal.response()

    with_value = for %{component: %{value: _value} = input} <- components, do: input.custom_id

    assert with_value == []
  end

  # A checkbox group is required unless it says not: nothing checked is
  # an answer here.
  test "draws Poll settings as a checkbox group no box of which has to be checked, each unchecked" do
    %{data: %{components: components}} =
      @event_id |> DatePollForm.form(%{}) |> DatePollModal.response()

    assert List.last(components).component == %{
             type: 22,
             custom_id: "settings",
             required: false,
             min_values: 0,
             max_values: 2,
             options: [
               %{value: "bump_every_day", label: "Bump every day", default: false},
               %{value: "auto_accept", label: "Auto-accept the clear leader", default: false}
             ]
           }
  end
end
