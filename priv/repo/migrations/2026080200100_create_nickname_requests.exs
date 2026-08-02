defmodule Pleroma.Repo.Migrations.CreateNicknameRequests do
  use Ecto.Migration

  def up() do
    raise """
    This is a draft and not meant to be applied.
    Before becoming ready, migration ID needs to be updated too!
    """

    create table(:nickname_requests) do
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :nickname, :text, null: false
      add :state, :integer, null: false
      add :user_comment, :text
      add :mod_comment, :text

      timestamps(updated_at: false, type: :utc_datetime)
      add :processed_at, :utc_datetime
    end

    # nicknames (not counting rejected ones) must be case-insensitively be unique
    add(
      index(:nickname_requests, [~s'LOWER(nickname)'],
        name: :nickname_requests_casefolded_nickname_index,
        where: "(state <> 3)",
        unique: true
      )
    )

    # at most one pending request per user
    add(
      index(:nickname_requests, [:user_id],
        name: :nickname_requests_unique_pending,
        where: "(state = 1)",
        unique: true
      )
    )

    # for fetching history and counting past names
    add(index(:nickname_requests, [:user_id]))

    # Fill initial requests for already existing users
    """
    INSERT INTO nickname_requests (user_id, nickname, state, mod_comment, inserted_at, processed_at)
      SELECT id, nickname, 2, 'registration', inserted_at, inserted_at
      FROM users
      WHERE local AND nickname IS NOT NULL
    ;
    """
    |> execute()
  end

  def down() do
    # automatically drops constraints and indices
    drop_if_exists table(:nickname_requests)
  end
end
