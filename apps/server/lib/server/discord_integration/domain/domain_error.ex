defmodule Server.DiscordIntegration.Domain.DomainError do
  @moduledoc """
  A business rule of the Discord Integration context that an input broke.
  Functions return its reason in `{:error, reason}`, so a broken rule is
  never mistaken for a bug.
  """

  defexception [:reason, :message]

  @type reason :: {:invalid, String.t()}

  @impl true
  def exception({_tag, message} = reason), do: %__MODULE__{reason: reason, message: message}
end
