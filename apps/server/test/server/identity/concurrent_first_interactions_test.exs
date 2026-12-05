defmodule Server.Identity.ConcurrentFirstInteractionsTest do
  # Two first interactions must each commit on a connection of their own,
  # as in production, so this test runs outside the SQL sandbox, against
  # real Postgres, and deletes what it stored. Not async: the sandbox mode
  # is global while it runs, and ExUnit runs sync tests after async ones.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.Identity.Application.ResolveDiscordPerson
  alias Server.Identity.Infrastructure.DiscordAccountRecord
  alias Server.Identity.Infrastructure.PersonRecord
  alias Server.Identity.RacingPersonRepository
  alias Server.Repo

  @discord_user_id "80351110224678913"
  @display_name "Racing Ada"

  setup do
    Sandbox.mode(Repo, :auto)
    delete_stored()

    on_exit(fn ->
      delete_stored()
      Sandbox.mode(Repo, :manual)
    end)
  end

  test "two first interactions at once store one Person and both return it" do
    input = %{discord_user_id: @discord_user_id, display_name: @display_name}
    expected_created_flags = [false, true]
    expected_persons_stored = 1

    click = fn ->
      Task.async(fn -> ResolveDiscordPerson.run(RacingPersonRepository, input) end)
    end

    tasks = [click.(), click.()]
    # Both found nobody before either stores its Person.
    assert_receive {:found_nobody, first_click}
    assert_receive {:found_nobody, second_click}
    send(first_click, :go)
    send(second_click, :go)
    [{:ok, first}, {:ok, second}] = Task.await_many(tasks)

    persons_stored =
      Repo.aggregate(from(p in PersonRecord, where: p.display_name == @display_name), :count)

    assert {first.person, Enum.sort([first.created?, second.created?]), persons_stored} ==
             {second.person, expected_created_flags, expected_persons_stored}
  end

  defp delete_stored do
    Repo.delete_all(from(a in DiscordAccountRecord, where: a.discord_user_id == @discord_user_id))
    Repo.delete_all(from(p in PersonRecord, where: p.display_name == @display_name))
  end
end
