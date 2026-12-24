"""Additive migration for the existing MySQL 5.7 idea table. Back up before deployment."""
from database import transaction


def migrate():
    # MySQL DDL auto-commits. Inspect first; rerunning resumes missing additions safely.
    with transaction() as c:
        # A new deployment may have no idea table yet; retain any existing application tables.
        c.execute("""CREATE TABLE IF NOT EXISTS idea (
            id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
            userName VARCHAR(30) NOT NULL,
            novel VARCHAR(255) NOT NULL,
            idea VARCHAR(5000) NOT NULL,
            time DATETIME NOT NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4""")
        c.execute("SHOW COLUMNS FROM idea")
        columns = {row["Field"]: row for row in c.fetchall()}
        required = {"id", "userName", "novel", "idea", "time"}
        if not required <= columns.keys():
            raise RuntimeError("Unexpected idea schema; migration stopped")
        changes = []
        if columns["novel"]["Type"].lower() != "varchar(255)":
            changes.append("MODIFY COLUMN novel VARCHAR(255) NOT NULL")
        additions = {
            "public_id": "CHAR(36) NULL",
            "client_id": "CHAR(36) NULL",
            "quote_text": "TEXT NULL",
            "chapter_title": "VARCHAR(255) NOT NULL DEFAULT ''",
            "book_author": "VARCHAR(100) NOT NULL DEFAULT ''",
            "theme_name": "VARCHAR(30) NOT NULL DEFAULT '水墨青绿'",
        }
        for name, definition in additions.items():
            if name not in columns:
                changes.append(f"ADD COLUMN `{name}` {definition}")
        if changes:
            c.execute("ALTER TABLE idea " + ", ".join(changes))
        c.execute("UPDATE idea SET public_id = UUID() WHERE public_id IS NULL")
        c.execute("SHOW INDEX FROM idea")
        indexes = {row["Key_name"] for row in c.fetchall()}
        if "uq_idea_public_id" not in indexes:
            c.execute("ALTER TABLE idea ADD UNIQUE KEY uq_idea_public_id (public_id)")
        if "ix_idea_client_time" not in indexes:
            c.execute("ALTER TABLE idea ADD KEY ix_idea_client_time (client_id, time)")
        c.execute("""CREATE TABLE IF NOT EXISTS share_pool_clients (
            id CHAR(36) NOT NULL PRIMARY KEY,
            token_hash CHAR(64) NOT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4""")
        c.execute("""CREATE TABLE IF NOT EXISTS idea_comments (
            id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
            public_id CHAR(36) NOT NULL,
            idea_id INT UNSIGNED NOT NULL,
            parent_id BIGINT UNSIGNED NULL,
            client_id CHAR(36) NOT NULL,
            user_name VARCHAR(30) NOT NULL,
            content VARCHAR(2000) NOT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            deleted_at DATETIME NULL,
            UNIQUE KEY uq_comment_public_id (public_id),
            KEY ix_comment_idea_id (idea_id, id),
            KEY ix_comment_parent (parent_id),
            KEY ix_comment_client_time (client_id, created_at),
            CONSTRAINT fk_comment_idea FOREIGN KEY (idea_id) REFERENCES idea(id),
            CONSTRAINT fk_comment_parent FOREIGN KEY (parent_id) REFERENCES idea_comments(id),
            CONSTRAINT fk_comment_client FOREIGN KEY (client_id) REFERENCES share_pool_clients(id)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4""")
        c.execute("""CREATE TABLE IF NOT EXISTS idea_likes (
            idea_id INT UNSIGNED NOT NULL,
            client_id CHAR(36) NOT NULL,
            is_liked TINYINT(1) NOT NULL DEFAULT 1,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (idea_id, client_id),
            KEY ix_like_count (idea_id, is_liked),
            CONSTRAINT fk_like_idea FOREIGN KEY (idea_id) REFERENCES idea(id),
            CONSTRAINT fk_like_client FOREIGN KEY (client_id) REFERENCES share_pool_clients(id)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4""")
    print("Share pool migration complete (original idea rows retained).")


if __name__ == "__main__":
    migrate()
