defmodule Bot.Discord.Infrastructure.DraftEventModal do
  @moduledoc """
  The form to draft an event (`Bot.Discord.Domain.DraftEventForm`) as the
  interaction response that opens it in Discord: a modal (response type
  9), each field a text input (component type 4) in an action row of its
  own. The New event button and `/event new` open it under one custom ID
  (`Bot.Discord.Infrastructure.NewEventForm`), and the Draft again button
  under its own. The Set place form (`Bot.Discord.Domain.PlaceForm`) has
  the same shape, so the Set place button opens it through this module
  too.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm

  # Discord's text input styles.
  @styles %{short: 1, paragraph: 2}

  @doc """
  The response that opens `form` (see `Bot.Discord.Domain.DraftEventForm`),
  under its custom ID.
  """
  @spec response(DraftEventForm.t()) :: %{
          type: 9,
          data: %{custom_id: String.t(), title: String.t(), components: [map()]}
        }
  def response(form) do
    %{
      type: 9,
      data: %{
        custom_id: ButtonId.encode(form.form_id),
        title: form.title,
        components: Enum.map(form.fields, &%{type: 1, components: [text_input(&1)]})
      }
    }
  end

  # A field with no example or no prefill leaves the key out, as Discord
  # takes an absent one.
  defp text_input(field) do
    %{
      type: 4,
      custom_id: field.id,
      label: field.label,
      style: Map.fetch!(@styles, field.style),
      required: field.required?,
      min_length: field.min_length,
      max_length: field.max_length
    }
    |> put_present(:placeholder, field.placeholder)
    |> put_present(:value, field.value)
  end

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)
end
