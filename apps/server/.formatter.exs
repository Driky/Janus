[
  import_deps: [:ecto, :ecto_sql, :open_api_spex, :phoenix, :stream_data],
  subdirectories: ["priv/*/migrations"],
  inputs: [
    "*.{ex,exs}",
    "{.formatter,.credo}.exs",
    "{config,lib,test}/**/*.{ex,exs}",
    "priv/*/seeds.exs"
  ]
]
