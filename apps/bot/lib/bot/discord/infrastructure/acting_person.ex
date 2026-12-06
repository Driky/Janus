defmodule Bot.Discord.Infrastructure.ActingPerson do
  @moduledoc """
  Resolves the Person behind the member who acts in an interaction
  (`Bot.Discord.Application.ResolveActingPerson`, with the member translated
  by `Bot.Discord.Infrastructure.ActingMember`), the step every interaction
  the bot handles takes once it is acknowledged and Discord's 3 seconds are
  no longer running, and before its handler's work.
  `Bot.Discord.Infrastructure.InteractionHandling` is its one caller: it
  runs every handler, and hands it the resolution.

  A Person registered by this interaction is logged at info, by ID only. A
  failure is logged as a warning and a crash as an error, and the
  interaction goes on: the handler gets the member all the same, or
  `:error` after a crash. It does wait for the outcome: the resolution has
  the server client's 3 second timeout, and reading the member's admin
  rights first waits up to 2 seconds for Discord when the guild cache
  misses the guild (see `Bot.Discord.Infrastructure.ActingMember`). So when
  the server hangs, the handler's work comes about 3 seconds later, and at
  worst about 5. That is fine, since Discord lets the bot edit a deferred
  response for 15 minutes.
  """

  alias Bot.Discord.Application.ResolveActingPerson
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Nostrum.Struct.Interaction

  require Logger

  @typedoc """
  What resolving the acting Person gives the interaction's handler: the
  acting member it read, whatever the server answered, or `:error` when
  resolving crashed and there is no member.
  """
  @type resolution :: {:ok, DiscordMember.t()} | {:unresolved, DiscordMember.t()} | :error

  @doc """
  Resolves the Person acting in `interaction`, logs the outcome and returns
  the acting member it read, whatever the resolution gave, so a handler
  that gates on who acts reads the member once; after a crash, which it
  logs, there is no member, and it returns `:error`. Never raises:
  whatever happens, the interaction goes on.
  """
  @spec resolve(Interaction.t()) :: resolution()
  def resolve(interaction) do
    member = ActingMember.from_interaction(interaction)
    resolution = ResolveActingPerson.run(server(), member)
    log_resolution(interaction, resolution)

    case resolution do
      {:ok, _person} -> {:ok, member}
      {:error, _reason} -> {:unresolved, member}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Resolving the acting Person of interaction #{interaction.id} crashed: #{crash}"
      )

      :error
  end

  defp log_resolution(interaction, resolution) do
    case resolution do
      {:ok, %{person_id: person_id, created?: true}} ->
        Logger.info(
          "Registered Person #{person_id} for the member acting in interaction #{interaction.id}."
        )

      {:ok, %{created?: false}} ->
        :ok

      # The server client logged the cause; this line says which interaction
      # went on without its Person.
      {:error, reason} ->
        Logger.warning(
          "Went on with interaction #{interaction.id} without the acting Person: " <>
            "resolving it failed (#{inspect(reason)})."
        )
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
