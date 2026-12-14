defmodule Bot.Discord.Infrastructure.DatePollModal do
  @moduledoc """
  The Open date poll form (`Bot.Discord.Domain.DatePollForm`) as the
  interaction response that opens it in Discord: a modal (response type
  9) whose every field is a Label (component type 18), with the field's
  label and the hint under it, wrapping one component: a text input (type
  4) for a field typed in, or a checkbox group (type 22) for Poll
  settings. A checkbox group only goes in a Label, so the text inputs are
  in Labels too, not in the action rows of the bot's other forms
  (`Bot.Discord.Infrastructure.DraftEventModal`), which Discord
  deprecates in a form. Discord hands a submission back in the same
  shape, each Label with its component, a text input with its `value`
  and a checkbox group with the `values` of the boxes checked
  (`Bot.Discord.Infrastructure.SetupCardChange.submitted/1` and
  `picked/1`).
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePollForm

  @label 18
  @text_input 4
  @checkbox_group 22

  # Discord's text input styles.
  @styles %{short: 1, paragraph: 2}

  @doc "The response that opens `form`, under its custom ID."
  @spec response(DatePollForm.t()) :: %{
          type: 9,
          data: %{custom_id: String.t(), title: String.t(), components: [map()]}
        }
  def response(form) do
    %{
      type: 9,
      data: %{
        custom_id: ButtonId.encode(form.form_id),
        title: form.title,
        components: Enum.map(form.fields, &label/1)
      }
    }
  end

  defp label(field) do
    %{
      type: @label,
      label: field.label,
      description: field.description,
      component: component(field)
    }
  end

  # A field with no prefill leaves the key out, as Discord takes an
  # absent one.
  defp component(%{kind: :text} = field) do
    input = %{
      type: @text_input,
      custom_id: field.id,
      style: Map.fetch!(@styles, field.style),
      required: true,
      min_length: field.min_length,
      max_length: field.max_length,
      placeholder: field.placeholder
    }

    if field.value, do: Map.put(input, :value, field.value), else: input
  end

  # No box has to be checked: a group is required unless it says not.
  defp component(%{kind: :checkboxes} = field) do
    %{
      type: @checkbox_group,
      custom_id: field.id,
      required: false,
      min_values: 0,
      max_values: length(field.boxes),
      options:
        for(box <- field.boxes, do: %{value: box.value, label: box.label, default: box.checked?})
    }
  end
end
