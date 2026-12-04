defmodule Bot.Discord.Infrastructure do
  @moduledoc """
  The Discord context's infrastructure layer: adapters to Discord through
  Nostrum, such as `Bot.Discord.Infrastructure.Consumer`. It may use the
  domain and application layers; see `Bot.Discord`.
  """

  use Boundary, deps: [Bot.Discord.Domain, Bot.Discord.Application], exports: []
end
