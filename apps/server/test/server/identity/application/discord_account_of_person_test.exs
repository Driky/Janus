defmodule Server.Identity.Application.DiscordAccountOfPersonTest do
  use ExUnit.Case, async: true

  import Mox

  alias Server.Identity.Application.DiscordAccountOfPerson
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.PersonRepositoryMock

  setup :verify_on_exit!

  # A web-only Person signs in by email and has no Discord account. The
  # email identity is not built yet, so `Person.new/3` cannot make one
  # today: the Person is built as the repository will give it once it is,
  # its identities holding no Discord account.
  test "gives no Discord user ID, and the display name, for a Person with no Discord account" do
    person_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
    expected_person_id = PersonId.new!(person_id)
    expected_account = %{discord_user_id: nil, display_name: "Bea"}

    web_only = %Person{
      id: expected_person_id,
      display_name: DisplayName.new!("Bea"),
      identities: []
    }

    expect(PersonRepositoryMock, :fetch, fn ^expected_person_id -> {:ok, web_only} end)

    assert DiscordAccountOfPerson.run(PersonRepositoryMock, person_id) == {:ok, expected_account}
  end
end
