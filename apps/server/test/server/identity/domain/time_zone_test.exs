defmodule Server.Identity.Domain.TimeZoneTest do
  use ExUnit.Case, async: true

  alias Server.Identity.Domain.TimeZone

  for name <- ["Europe/Paris", "America/New_York", "Asia/Kolkata", "Etc/UTC", "UTC"] do
    test "accepts the IANA time zone #{name} as it is spelled" do
      name = unquote(name)

      assert {:ok, %TimeZone{name: ^name}} = TimeZone.new(name)
    end
  end
end
