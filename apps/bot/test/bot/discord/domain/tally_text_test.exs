defmodule Bot.Discord.Domain.TallyTextTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.TallyText

  @saturday_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @sunday_id "0193f1a2-7b3c-7def-8123-456789abcd03"
  @monday_id "0193f1a2-7b3c-7def-8123-456789abcd04"

  for {yes_count, if_needed_count, expected_counts} <- [
        {5, 2, "5 yes · 2 if needed"},
        {5, 0, "5 yes"},
        {0, 3, "3 if needed"},
        {0, 0, "nobody yet"}
      ] do
    test "writes #{yes_count} yes and #{if_needed_count} if needed as \"#{expected_counts}\"" do
      option = %{
        option_id: @saturday_id,
        starts_at: ~U[2027-06-12 16:00:00Z],
        yes_count: unquote(yes_count),
        if_needed_count: unquote(if_needed_count)
      }

      assert TallyText.counts(option) == unquote(expected_counts)
    end
  end

  for {title, leader, expected_marks} <- [
        {"marks the clear leader alone", {:clear_leader, @saturday_id}, [" · leads", "", ""]},
        {"marks each option of a tie", {:tie, [@saturday_id, @sunday_id]},
         [" · tied", " · tied", ""]},
        {"marks no option while nobody is available", :none, ["", "", ""]}
      ] do
    test title do
      leader = unquote(Macro.escape(leader))

      marks = Enum.map([@saturday_id, @sunday_id, @monday_id], &TallyText.mark(leader, &1))

      assert marks == unquote(expected_marks)
    end
  end

  test "writes the counts then the mark" do
    assert TallyText.marked_counts(saturday(), {:clear_leader, @saturday_id}) ==
             "5 yes · 2 if needed · leads"
  end

  test "sets the counts and the mark apart from a date option's start" do
    assert TallyText.after_start(saturday(), {:clear_leader, @saturday_id}) ==
             " · 5 yes · 2 if needed · leads"
  end

  defp saturday do
    %{
      option_id: @saturday_id,
      starts_at: ~U[2027-06-12 16:00:00Z],
      yes_count: 5,
      if_needed_count: 2
    }
  end
end
