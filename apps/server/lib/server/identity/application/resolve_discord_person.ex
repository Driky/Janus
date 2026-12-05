defmodule Server.Identity.Application.ResolveDiscordPerson do
  @moduledoc """
  Resolves the Person behind a Discord account, registering one on first
  sight: a member's first interaction with the bot gives them a Person, so
  their history belongs to them, not to a Discord ID.

  A Person already linked to the account comes back unchanged: the display
  name given is used only to register a new one.
  """

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DiscordUserId
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.Person

  @type input :: %{discord_user_id: String.t(), display_name: String.t()}
  @type result :: %{person: Person.t(), created?: boolean()}

  @typedoc """
  Which field of the input broke a rule, as the path of keys to it, and the
  rule.
  """
  @type error :: {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), input()) :: {:ok, result()} | {:error, error()}
  def run(persons, %{discord_user_id: discord_user_id, display_name: display_name}) do
    with {:ok, user_id} <- valid([:discord_user_id], DiscordUserId.new(discord_user_id)) do
      case persons.find_by_discord_user_id(user_id) do
        {:ok, person} -> {:ok, %{person: person, created?: false}}
        {:error, :not_found} -> register(persons, user_id, display_name)
      end
    end
  end

  defp valid(_field_path, {:ok, value}), do: {:ok, value}

  defp valid(field_path, {:error, {:invalid, message}}),
    do: {:error, {:invalid, field_path, message}}

  # The display name is checked only here: a returning member's Person
  # comes back whatever name they send today.
  defp register(persons, user_id, display_name) do
    with {:ok, display_name} <- valid([:display_name], DisplayName.new(display_name)) do
      {:ok, person} = Person.new(persons.next_id(), display_name, [DiscordAccount.new(user_id)])
      add(persons, person, user_id)
    end
  end

  # The unique Discord account decides a race between two first
  # interactions: the Person stored first wins, and the other call returns
  # it, as if it had found it.
  defp add(persons, person, user_id) do
    case persons.add(person) do
      :ok ->
        {:ok, %{person: person, created?: true}}

      # The winner cannot be gone by the time of this read: nothing deletes
      # a Person or unlinks a Discord account. Should something ever do so,
      # this match must handle :not_found instead of crashing.
      {:error, :discord_account_taken} ->
        {:ok, winner} = persons.find_by_discord_user_id(user_id)
        {:ok, %{person: winner, created?: false}}
    end
  end
end
