defmodule Bot.Discord.Infrastructure.ActingPerson do
  @moduledoc """
  Resolves the Person behind the member who acts in an interaction
  (`Bot.Discord.Application.ResolveActingPerson`, with the member translated
  by `Bot.Discord.Infrastructure.ActingMember`), the step every interaction
  the bot handles starts with, once it is acknowledged and Discord's 3
  seconds are no longer running.

  A Person registered by this interaction is logged at info, by ID only. A
  failure is logged as a warning and a crash as an error, and the
  interaction goes on: its answer does not depend on the outcome. It does
  wait for it: the resolution has the server client's 3 second timeout,
  and reading the member's admin rights first waits up to 2 seconds for
  Discord when the guild cache misses the guild (see
  `Bot.Discord.Infrastructure.ActingMember`). So when the server hangs,
  what the interaction does next comes about 3 seconds later, and at worst
  about 5. That is fine, since Discord lets the bot edit a deferred
  response for 15 minutes.
  """

  alias Bot.Discord.Application.ResolveActingPerson
  alias Bot.Discord.Infrastructure.ActingMember
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  Resolves the Person acting in `interaction` and logs the outcome. Never
  raises: whatever happens, the interaction goes on.
  """
  @spec resolve(Interaction.t()) :: :ok
  def resolve(interaction) do
    member = ActingMember.from_interaction(interaction)

    case ResolveActingPerson.run(server(), member) do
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
  catch
    kind, reason ->
      crash = format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Resolving the acting Person of interaction #{interaction.id} crashed: #{crash}"
      )
  end

  # Exception.format/3 prints the arguments a stack frame carries, as the top
  # frame of a FunctionClauseError does, and the interaction holds the
  # member's names: each frame shows its function's arity instead.
  defp format_without_arguments(kind, reason, stacktrace) do
    frames =
      Enum.map(stacktrace, fn
        {module, function, args, location} when is_list(args) ->
          {module, function, length(args), location}

        frame ->
          frame
      end)

    Exception.format_banner(kind, reason, frames) <> "\n" <> Exception.format_stacktrace(frames)
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
