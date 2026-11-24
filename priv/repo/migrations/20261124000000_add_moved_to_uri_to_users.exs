defmodule Pleroma.Repo.Migrations.AddMovedToUriToUsers do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :moved_to_uri, :text
    end
  end
end
