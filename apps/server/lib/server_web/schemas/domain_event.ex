defmodule ServerWeb.Schemas.DomainEvent do
  @moduledoc """
  The envelope of every domain event the server publishes: a `oneOf` of the
  variants below, keyed by their `type` property.

  The list of variants is the single place an event is registered: the
  `oneOf`, the discriminator's mapping and `ServerWeb.ApiSpec`'s components
  all derive from it, so adding an event means writing its variant module
  and adding it here.
  """

  @behaviour OpenApiSpex.Schema

  alias OpenApiSpex.{Discriminator, Schema}
  alias ServerWeb.Schemas.{EventCancelled, RosterChanged}

  @title "DomainEvent"
  @discriminator_property "type"
  @variants [RosterChanged, EventCancelled]

  @doc "The variant schema modules, in the order the `oneOf` lists them."
  @spec variants() :: [module()]
  def variants, do: @variants

  # Built at runtime rather than with OpenApiSpex.schema/2: the variants'
  # titles come from their own schemas.
  @impl OpenApiSpex.Schema
  def schema do
    %Schema{
      title: @title,
      type: :object,
      oneOf: @variants,
      discriminator: %Discriminator{
        propertyName: @discriminator_property,
        mapping: Map.new(@variants, &mapping_entry/1)
      }
    }
  end

  defp mapping_entry(variant) do
    title = variant.schema().title
    {title, "#/components/schemas/#{title}"}
  end
end
