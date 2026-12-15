defmodule ServerWeb.Schemas.DatePollTest do
  use ExUnit.Case, async: true

  import OpenApiSpex.TestAssertions

  alias OpenApiSpex.Cast
  alias ServerWeb.ApiSpec

  @schema_title "DatePoll"
  @poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"
  @saturday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"
  @sunday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03"
  @ada_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a04"
  @grace_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a05"

  # Ada, on the roster, is available on both days; Grace voted, then
  # withdrew, so her ballot is kept and counts for nothing. Saturday leads
  # with one yes; Sunday has one if needed.
  @ada_ballot %{
    "person_id" => @ada_id,
    "counted" => true,
    "answers" => [
      %{"option_id" => @saturday_id, "answer" => "yes"},
      %{"option_id" => @sunday_id, "answer" => "if_needed"}
    ]
  }
  @grace_ballot %{
    "person_id" => @grace_id,
    "counted" => false,
    "answers" => [
      %{"option_id" => @saturday_id, "answer" => "no"},
      %{"option_id" => @sunday_id, "answer" => "yes"}
    ]
  }
  @open_poll %{
    "id" => @poll_id,
    "status" => "open",
    "closed_reason" => nil,
    "opened_at" => "2099-06-01T09:00:00Z",
    "deadline_at" => "2099-06-10T16:00:00Z",
    "duration_minutes" => 180,
    "time_zone" => "Europe/Paris",
    "bump_every_day" => false,
    "auto_accept" => true,
    "chosen_option_id" => nil,
    "options" => [
      %{
        "id" => @saturday_id,
        "starts_at" => "2099-06-13T16:00:00Z",
        "yes_count" => 1,
        "if_needed_count" => 0
      },
      %{
        "id" => @sunday_id,
        "starts_at" => "2099-06-14T16:00:00Z",
        "yes_count" => 0,
        "if_needed_count" => 1
      }
    ],
    "leader" => %{"kind" => "clear_leader", "option_id" => @saturday_id},
    "ballots" => [@ada_ballot, @grace_ballot],
    "own_ballot" => @ada_ballot
  }

  test "describes an open poll: its options with their tally, a clear leader, every ballot counted or not, and the reader's own" do
    assert_schema(@open_poll, @schema_title, ApiSpec.spec())
  end

  # A reader acting for no Person, or one who has not voted, has no ballot
  # of their own; with nobody available nothing leads the tally.
  test "describes an open poll nobody voted on, read by no Person: no leader, no ballot, none of the reader's own" do
    poll =
      Map.merge(@open_poll, %{
        "options" => Enum.map(@open_poll["options"], &no_votes/1),
        "leader" => %{"kind" => "none"},
        "ballots" => [],
        "own_ballot" => nil
      })

    assert_schema(poll, @schema_title, ApiSpec.spec())
  end

  test "describes a tie by the date options tied" do
    poll =
      Map.put(@open_poll, "leader", %{"kind" => "tie", "option_ids" => [@saturday_id, @sunday_id]})

    assert_schema(poll, @schema_title, ApiSpec.spec())
  end

  # A poll closes once, by one of five ways; a pick, or auto-accept at the
  # deadline, also chooses one of its options.
  for {reason, chosen_option_id} <- [
        {"deadline", nil},
        {"deadline", @saturday_id},
        {"organizer", nil},
        {"pick", @sunday_id},
        {"set_date", nil},
        {"cancel", nil}
      ] do
    test "describes a poll closed by #{reason}, #{if chosen_option_id, do: "one date option chosen", else: "no date chosen"}" do
      poll =
        Map.merge(@open_poll, %{
          "status" => "closed",
          "closed_reason" => unquote(reason),
          "chosen_option_id" => unquote(chosen_option_id)
        })

      assert_schema(poll, @schema_title, ApiSpec.spec())
    end
  end

  # The contract is closed: a value it does not name fails the server's own
  # tests instead of reaching the clients undeclared.
  for {label, path, value, expected_reason} <- [
        {"a status other than open or closed", ["status"], "replaced", :invalid_enum},
        {"a closed reason other than the five", ["closed_reason"], "reschedule", :invalid_enum},
        {"an answer other than yes, if_needed or no", ["own_ballot", "answers", 0, "answer"],
         "maybe", :invalid_enum},
        {"a negative count", ["options", 0, "yes_count"], -1, :minimum},
        {"a single date option", ["options"],
         [
           %{
             "id" => @saturday_id,
             "starts_at" => "2099-06-13T16:00:00Z",
             "yes_count" => 0,
             "if_needed_count" => 0
           }
         ], :min_items},
        {"a leader of a kind it does not know", ["leader"], %{"kind" => "runner_up"},
         :invalid_discriminator_value},
        {"a clear leader without its date option", ["leader"], %{"kind" => "clear_leader"},
         :missing_field},
        {"a tie of one date option", ["leader"],
         %{"kind" => "tie", "option_ids" => [@saturday_id]}, :min_items},
        {"an undeclared field", ["max_headcount"], 12, :unexpected_field}
      ] do
    test "refuses a poll with #{label}" do
      expected_reason = unquote(expected_reason)
      poll = put_in(@open_poll, access(unquote(path)), unquote(Macro.escape(value)))

      # A nullable reference is a oneOf, whose refusal comes with the
      # reasons of what it wraps.
      assert {:error, errors} = cast(poll)
      assert expected_reason in Enum.map(errors, & &1.reason)
    end
  end

  # A server older than auto-accept leaves it out, its polls choosing no
  # date: the one field whose absence says something.
  test "describes a poll without auto_accept, as an older server answers it" do
    assert_schema(Map.delete(@open_poll, "auto_accept"), @schema_title, ApiSpec.spec())
  end

  for field <- Map.keys(@open_poll) -- ["auto_accept"] do
    test "refuses a poll without #{field}: null says none, an absent field says nothing" do
      expected_reason = :missing_field
      poll = Map.delete(@open_poll, unquote(field))

      assert {:error, [%Cast.Error{reason: ^expected_reason}]} = cast(poll)
    end
  end

  # A path of keys and list indexes, as put_in/3 takes it.
  defp access(path), do: Enum.map(path, &if(is_integer(&1), do: Access.at(&1), else: &1))

  defp no_votes(option), do: %{option | "yes_count" => 0, "if_needed_count" => 0}

  defp cast(poll) do
    spec = ApiSpec.spec()
    OpenApiSpex.cast_value(poll, spec.components.schemas[@schema_title], spec)
  end
end
