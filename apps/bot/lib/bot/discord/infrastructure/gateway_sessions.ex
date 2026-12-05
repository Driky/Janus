defmodule Bot.Discord.Infrastructure.GatewaySessions do
  @moduledoc """
  Reads the state of the bot's gateway shard sessions, for
  `Bot.Discord.Infrastructure.HealthFile`. `NostrumGatewaySessions` reads
  them from Nostrum; the tests replace it with a mock, since Nostrum does
  not run in tests.
  """

  alias Bot.Discord.Infrastructure.GatewayHealth

  @doc """
  The state of every shard session, or why it could not be read, for
  example because a session did not answer in time.
  """
  @callback list() :: {:ok, [GatewayHealth.session()]} | {:error, term()}
end
