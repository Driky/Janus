defmodule Server.EventPlanning.Domain.TimeZoneTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.TimeZone

  for name <- ["Europe/Paris", "America/New_York", "Asia/Kolkata", "Etc/UTC", "UTC"] do
    test "accepts the IANA time zone #{name} as it is spelled" do
      name = unquote(name)

      assert {:ok, %TimeZone{name: ^name}} = TimeZone.new(name)
    end
  end

  # The IANA database's spelling only: the database the server uses lists
  # no names to match another letter case against.
  for {label, name} <- [
        {"a name the IANA database does not know", "Mars/Olympus_Mons"},
        {"a misspelled name", "Europe/Pariss"},
        {"a name in another letter case", "europe/paris"},
        {"an empty name", ""},
        {"an offset rather than a zone", "+02:00"},
        {"nothing", nil}
      ] do
    test "rejects #{label}" do
      name = unquote(name)

      assert {:error, {:invalid, _message}} = TimeZone.new(name)
    end
  end
end
