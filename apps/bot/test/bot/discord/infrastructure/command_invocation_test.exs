defmodule Bot.Discord.Infrastructure.CommandInvocationTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.CommandInvocation
  alias Nostrum.Struct.ApplicationCommandInteractionData

  # Discord's option type for a subcommand, which the tests read from here.
  test "names Discord's option type for a subcommand" do
    assert CommandInvocation.subcommand_type() == 1
  end

  # The logs name whatever the interaction holds and never take the
  # gateway's word for its shape: a subcommand whose name is not a string
  # is no subcommand, and naming the command must not raise on it.
  test "names a command whose subcommand option's name is not a string as the command alone" do
    data = %ApplicationCommandInteractionData{
      name: "event",
      options: [%{type: CommandInvocation.subcommand_type(), name: %{"not" => "a name"}}]
    }

    assert CommandInvocation.subcommand(data) == nil
    assert CommandInvocation.logged_name(data) == ~s("event")
  end
end
