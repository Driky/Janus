defmodule Server.Repo.Migrations.RequireATrimmedPlaceInEventPlanningEvents do
  use Ecto.Migration

  # The rules of a place that SQL can check exactly, as the domain's Place
  # keeps them: a place is never empty, and never starts or ends with
  # whitespace. Place trims with String.trim/1, which removes the code
  # points of Unicode's White_Space property, so the class below lists
  # those 25 code points, no more: a place Place accepts never starts or
  # ends with one, and the check never refuses it. A null place, none set,
  # passes, as a check does on null. Its bound of 1024 graphemes stays in
  # the domain alone: Postgres counts no graphemes, and a grapheme has no
  # bound in code points. Adding the check validates every stored row, so
  # the migration fails, naming the constraint, while any place breaks it;
  # only the repository writes a place, from a Place, so none should.
  # Reverting it drops the check.
  @white_space "[\\u0009-\\u000D\\u0020\\u0085\\u00A0\\u1680\\u2000-\\u200A" <>
                 "\\u2028\\u2029\\u202F\\u205F\\u3000]"

  def change do
    create constraint(:events, :place_is_trimmed_and_not_blank,
             prefix: "event_planning",
             check: "place <> '' AND place !~ '^#{@white_space}|#{@white_space}$'"
           )
  end
end
