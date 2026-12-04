This is a JSON API written using the Phoenix web framework.

The Elixir, Mix and test guidelines it shares with the bot are in [docs/agents/elixir.md](../../docs/agents/elixir.md).

## Project guidelines

- The gate is the lefthook pre-push hook, which CI runs too. Run the server's checks by hand from the repository root with `vp exec lefthook run pre-push --force --job server`, and fix whatever fails
- The server is a JSON API only: the web UI is the SvelteKit app in `apps/web`, so there are no HTML views, LiveView, assets or sessions here
- The API is described by OpenAPI through `open_api_spex`: each controller of a route under `/api` declares its operations with `OpenApiSpex.ControllerSpecs`, and request and response schemas live under `lib/server_web/schemas`. After changing an API route, controller operation or schema, run `mix api.gen` in `apps/server` and commit the regenerated `api/openapi.json` and clients; the `contract-drift` job (`vp exec lefthook run pre-push --force --job contract-drift`) fails otherwise
- No HTTP client is a dependency. Do not add one without a story that needs it

<!-- usage-rules-start -->

<!-- phoenix:phoenix-start -->
## Phoenix guidelines

- Remember Phoenix router `scope` blocks include an optional alias which is prefixed for all routes within the scope. **Always** be mindful of this when creating routes within a scope to avoid duplicate module prefixes.

- You **never** need to create your own `alias` for route definitions! The `scope` provides the alias, ie:

      scope "/admin", AppWeb.Admin do
        pipe_through :api

        get "/users", UserController, :index
      end

  the UserController route would point to the `AppWeb.Admin.UserController` module

- `Phoenix.View` no longer is needed or included with Phoenix, don't use it
<!-- phoenix:phoenix-end -->

<!-- phoenix:ecto-start -->
## Ecto Guidelines

- **Always** preload Ecto associations in queries when they'll be accessed in JSON views or serialization, ie a message that needs to reference the `message.user.email`
- Remember `import Ecto.Query` and other supporting modules when you write `seeds.exs`
- `Ecto.Schema` fields always use the `:string` type, even for `:text`, columns, ie: `field :name, :string`
- `Ecto.Changeset.validate_number/2` **DOES NOT SUPPORT the `:allow_nil` option**. By default, Ecto validations only run if a change for the given field exists and the change value is not nil, so such as option is never needed
- You **must** use `Ecto.Changeset.get_field(changeset, :field)` to access changeset fields
- Fields which are set programmatically, such as `user_id`, must not be listed in `cast` calls or similar for security purposes. Instead they must be explicitly set when creating the struct
- **Always** invoke `mix ecto.gen.migration migration_name_using_underscores` when generating migration files, so the correct timestamp and conventions are applied
<!-- phoenix:ecto-end -->

<!-- usage-rules-end -->