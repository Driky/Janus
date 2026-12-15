defmodule Bot.Discord.Domain.ButtonIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Domain.ButtonId

  # Some buttons, such as the pinned post's, belong to no event.
  test "encodes a button not tied to an event as its action alone" do
    action = "ping"
    expected_custom_id = "ping"

    {:ok, button_id} = ButtonId.new(action)

    assert ButtonId.encode(button_id) == expected_custom_id
  end

  test "encodes an event's button as its action and the event ID joined by a colon" do
    action = "interested"
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    expected_custom_id = "interested:0193f1a2-7b3c-7def-8123-456789abcdef"

    {:ok, button_id} = ButtonId.new(action, event_id)

    assert ButtonId.encode(button_id) == expected_custom_id
  end

  # Going and Can't make it, drawn for a scheduled event, carry the number
  # of the date they were drawn for, so a click on one drawn for another
  # date is told apart.
  test "encodes an event's button drawn for a date as its action, the event ID and the number of the date joined by colons" do
    action = "confirm_attendance"
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    schedule_event_version = 12
    expected_custom_id = "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef:12"

    {:ok, button_id} = ButtonId.new(action, event_id, schedule_event_version)

    assert {ButtonId.encode(button_id), ButtonId.schedule_event_version(button_id)} ==
             {expected_custom_id, schedule_event_version}
  end

  # Close poll is drawn for one poll, so a click on it once another poll
  # replaced that one is told apart.
  test "encodes an event's button drawn for a date poll as its action, the event ID and the poll's ID joined by colons, and decodes it back" do
    action = "close_date_poll"
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    date_poll_id = "0193f1a2-7b3c-7def-8123-456789abcd01"

    expected_custom_id =
      "close_date_poll:0193f1a2-7b3c-7def-8123-456789abcdef:0193f1a2-7b3c-7def-8123-456789abcd01"

    {:ok, button_id} = ButtonId.new_for_date_poll(action, event_id, date_poll_id)

    assert {ButtonId.encode(button_id), ButtonId.date_poll_id(button_id),
            ButtonId.decode(expected_custom_id)} ==
             {expected_custom_id, date_poll_id, {:ok, button_id}}
  end

  # The colon separates the action from the event ID, so an action never
  # holds one.
  for {label, action} <- [
        {"no character", ""},
        {"an uppercase letter", "Interested"},
        {"a leading digit", "1st_choice"},
        {"a leading underscore", "_interested"},
        {"a hyphen", "ping-again"},
        {"a colon", "ping:again"},
        {"a space", "ping again"},
        {"a letter outside ASCII", "intéressé"}
      ] do
    test "rejects an action with #{label}" do
      action = unquote(action)

      assert ButtonId.new(action) == {:error, :invalid_action}
    end
  end

  # The server sends event IDs in this one form, so any other is not one of
  # its IDs. No event ID at all is one an event loaded without its ID would
  # hand over: its buttons would carry none, and every click on them would
  # be refused.
  for {label, event_id} <- [
        {"no value at all", nil},
        {"no character", ""},
        {"uppercase hex", "0193F1A2-7B3C-7DEF-8123-456789ABCDEF"},
        {"braces", "{0193f1a2-7b3c-7def-8123-456789abcdef}"},
        {"no hyphens", "0193f1a27b3c7def8123456789abcdef"},
        {"a missing digit", "0193f1a2-7b3c-7def-8123-456789abcde"},
        {"a character that is not hex", "0193f1a2-7b3c-7def-8123-456789abcdeg"},
        {"a trailing newline", "0193f1a2-7b3c-7def-8123-456789abcdef\n"}
      ] do
    test "rejects an event ID with #{label}" do
      action = "interested"
      event_id = unquote(event_id)

      assert ButtonId.new(action, event_id) == {:error, :invalid_event_id}
    end
  end

  # A poll loaded without its ID would draw a button that closes none.
  for {label, date_poll_id} <- [
        {"no value at all", nil},
        {"no character", ""},
        {"uppercase hex", "0193F1A2-7B3C-7DEF-8123-456789ABCD01"},
        {"a date's number", "12"}
      ] do
    test "rejects a date poll ID with #{label}" do
      action = "close_date_poll"
      event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"

      assert ButtonId.new_for_date_poll(action, event_id, unquote(date_poll_id)) ==
               {:error, :invalid_date_poll_id}
    end
  end

  # Discord hands back whatever custom ID a message carries, and the bot
  # trusts none of it: it never posted any of these.
  for {label, custom_id} <- [
        {"a third segment that is no number",
         "interested:0193f1a2-7b3c-7def-8123-456789abcdef:extra"},
        {"a date numbered zero", "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef:0"},
        {"a number with a leading zero",
         "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef:012"},
        {"a fourth segment after a date poll's ID",
         "close_date_poll:0193f1a2-7b3c-7def-8123-456789abcdef:0193f1a2-7b3c-7def-8123-456789abcd01:3"},
        {"a fourth segment", "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef:12:3"},
        {"more than 100 characters", String.duplicate("a", 101)},
        {"no string at all", nil}
      ] do
    test "rejects a custom ID with #{label} as malformed" do
      custom_id = unquote(custom_id)

      assert ButtonId.decode(custom_id) == {:error, :malformed}
    end
  end

  for {label, custom_id, expected_error} <- [
        {"an empty custom ID", "", :invalid_action},
        {"an empty action before the event ID", ":0193f1a2-7b3c-7def-8123-456789abcdef",
         :invalid_action},
        {"an action that is not lowercase snake case", "Ping", :invalid_action},
        {"an empty event ID after the colon", "interested:", :invalid_event_id},
        {"an event ID that is not a canonical UUID", "interested:not-a-uuid", :invalid_event_id}
      ] do
    test "rejects #{label}" do
      custom_id = unquote(custom_id)
      expected_error = unquote(expected_error)

      assert ButtonId.decode(custom_id) == {:error, expected_error}
    end
  end

  # A button posted before a restart is routed from its custom ID alone.
  property "decodes every custom ID it encodes back into the same button ID" do
    check all built <- built_button_id() do
      {:ok, button_id} = built

      assert button_id |> ButtonId.encode() |> ButtonId.decode() == {:ok, button_id}
    end
  end

  # Discord refuses a custom ID over 100 characters, so a button ID that
  # would not fit is never built. Actions run past the limit here so that
  # the property sees the IDs that would not fit.
  property "encodes every button ID it builds in at most 100 characters" do
    max_custom_id_length = 100

    # About a third of the drawn actions are too long and refused. A filter
    # clause inside `check all` gives up after 10 refusals in a row, which a
    # run hit now and then, so the filter here is filter/3, allowing 200.
    check all built <- filter(built_over_long_button_id(), &match?({:ok, _}, &1), 200) do
      {:ok, button_id} = built

      assert String.length(ButtonId.encode(button_id)) <= max_custom_id_length
    end
  end

  # The tables above name the rules; these try many more strings that break
  # one of them.
  property "rejects every action that is not lowercase snake case of at most 63 characters" do
    check all action <- invalid_action() do
      assert ButtonId.new(action) == {:error, :invalid_action}
    end
  end

  property "rejects every event ID that is not a canonical lowercase UUID" do
    action = "interested"

    check all event_id <- invalid_event_id() do
      assert ButtonId.new(action, event_id) == {:error, :invalid_event_id}
    end
  end

  # What new/2 returns for an event ID and an action of up to 100
  # characters, so past the limit, which it refuses.
  defp built_over_long_button_id do
    one_of([
      map(tuple({action(max_length: 100), event_id()}), fn {action, event_id} ->
        ButtonId.new(action, event_id)
      end),
      map(tuple({action(max_length: 100), event_id(), integer(1..1_000_000_000)}), fn {action,
                                                                                       event_id,
                                                                                       version} ->
        ButtonId.new(action, event_id, version)
      end),
      map(tuple({action(max_length: 100), event_id(), event_id()}), fn {action, event_id,
                                                                        date_poll_id} ->
        ButtonId.new_for_date_poll(action, event_id, date_poll_id)
      end)
    ])
  end

  # What new/1, new/2, new/3 or new_for_date_poll/3 returns for a valid
  # action and, three times in four, a valid event ID, with, one time in
  # four each, the number of a date or the ID of a date poll: the only way
  # the bot builds a button ID. Either makes the longest actions too long,
  # so those are drawn with actions short enough.
  defp built_button_id do
    one_of([
      map(action(), &ButtonId.new/1),
      map(tuple({action(), event_id()}), fn {action, event_id} ->
        ButtonId.new(action, event_id)
      end),
      map(tuple({action(max_length: 40), event_id(), positive_integer()}), fn {action, event_id,
                                                                               version} ->
        ButtonId.new(action, event_id, version)
      end),
      map(tuple({action(max_length: 26), event_id(), event_id()}), fn {action, event_id,
                                                                       date_poll_id} ->
        ButtonId.new_for_date_poll(action, event_id, date_poll_id)
      end)
    ])
  end

  # Lowercase snake case of 1 to `max_length` characters, by default the
  # longest an action may be.
  defp action(opts \\ []) do
    max_length = Keyword.get(opts, :max_length, 63)

    # The length is drawn on its own, evenly, so that long actions come up as
    # often as short ones whatever the generation size.
    gen all length <- integer(1..max_length),
            first <- string(?a..?z, length: 1),
            rest <- string([?a..?z, ?0..?9, ?_], length: length - 1) do
      first <> rest
    end
  end

  # A canonical UUID: lowercase hex in groups of 8, 4, 4, 4 and 12.
  defp event_id do
    gen all bytes <- binary(length: 16) do
      <<a::binary-4, b::binary-2, c::binary-2, d::binary-2, e::binary-6>> = bytes
      Enum.map_join([a, b, c, d, e], "-", &Base.encode16(&1, case: :lower))
    end
  end

  # An action broken one way: a character outside a to z, digits and
  # underscore anywhere in it, a first character that is not a letter, or
  # one character too many.
  defp invalid_action do
    one_of([
      gen all prefix <- string([?a..?z, ?0..?9, ?_]),
              character <- outside([?a..?z, ?0..?9, ?_..?_]),
              suffix <- string([?a..?z, ?0..?9, ?_]) do
        prefix <> character <> suffix
      end,
      gen all first <- string([?0..?9, ?_], length: 1),
              rest <- string([?a..?z, ?0..?9, ?_], max_length: 62) do
        first <> rest
      end,
      gen all length <- integer(64..200),
              rest <- string([?a..?z, ?0..?9, ?_], length: length - 1) do
        "a" <> rest
      end
    ])
  end

  # A string that is not a canonical UUID: one of another length, or a
  # canonical one with one character swapped for a character outside
  # lowercase hex and the hyphen, or with a hyphen swapped for a hex digit.
  defp invalid_event_id do
    one_of([
      filter(string(:printable, max_length: 80), &(String.length(&1) != 36)),
      gen all event_id <- event_id(),
              position <- integer(0..35),
              character <- outside([?0..?9, ?a..?f, ?-..?-]) do
        replace_at(event_id, position, character)
      end,
      gen all event_id <- event_id(),
              position <- member_of([8, 13, 18, 23]),
              digit <- string(Enum.concat(?0..?9, ?a..?f), length: 1) do
        replace_at(event_id, position, digit)
      end
    ])
  end

  # One printable character outside the codepoint `ranges`, mostly ASCII,
  # where the near misses such as uppercase letters and hyphens are.
  defp outside(ranges) do
    codepoints = frequency([{4, integer(32..126)}, {1, integer(127..0x2FFF)}])

    gen all codepoint <- filter(codepoints, &printable_outside?(&1, ranges)) do
      <<codepoint::utf8>>
    end
  end

  defp printable_outside?(codepoint, ranges),
    do: String.printable?(<<codepoint::utf8>>) and not Enum.any?(ranges, &(codepoint in &1))

  defp replace_at(string, position, character) do
    {before, <<_replaced::utf8, rest::binary>>} = String.split_at(string, position)
    before <> character <> rest
  end
end
