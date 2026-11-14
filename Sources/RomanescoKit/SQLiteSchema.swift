import Foundation

/// Durable, queryable schema for the local repository.
///
/// Live entities use typed columns so routine reads and writes never need to
/// decode or replace an aggregate snapshot. Codable payloads are reserved for
/// immutable history and synchronization records that are consumed whole.
enum SQLiteSchema {
    static let currentVersion = 6

    static func prepare(in database: SQLiteDatabase) throws {
        let storedVersion = try database.userVersion
        guard storedVersion <= currentVersion else {
            throw DomainError.unsupported(
                "The local database schema version \(storedVersion) is newer than this app supports (\(currentVersion))."
            )
        }

        if storedVersion == 0 {
            try createCurrentSchema(in: database)
        } else {
            var version = storedVersion
            if version == 1 {
                try migrateVersionOneToVersionTwo(in: database)
                version = 2
            }
            if version == 2 {
                try migrateVersionTwoToVersionThree(in: database)
                version = 3
            }
            if version == 3 {
                try migrateVersionThreeToVersionFour(in: database)
                version = 4
            }
            if version == 4 {
                try migrateVersionFourToVersionFive(in: database)
                version = 5
            }
            if version == 5 {
                try migrateVersionFiveToVersionSix(in: database)
            }
        }

        try validate(in: database)
    }

    private static func createCurrentSchema(in database: SQLiteDatabase) throws {
        try database.transaction {
            try database.execute(
                """
                CREATE TABLE metadata (
                    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
                    schema_version INTEGER NOT NULL,
                    device_id TEXT NOT NULL,
                    logical_counter INTEGER NOT NULL CHECK (logical_counter >= 0)
                );

                CREATE TABLE household (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    default_list_id TEXT NOT NULL,
                    created_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS household_members (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    cloud_identity TEXT NOT NULL UNIQUE,
                    name TEXT NOT NULL,
                    updated_at REAL NOT NULL,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1))
                );

                CREATE TABLE recipes (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    revision_id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    description_text TEXT NOT NULL,
                    raw_ingredients TEXT NOT NULL,
                    directions TEXT NOT NULL,
                    notes TEXT NOT NULL,
                    nutrition_text TEXT NOT NULL,
                    servings_text TEXT NOT NULL,
                    prep_time_text TEXT NOT NULL,
                    cook_time_text TEXT NOT NULL,
                    total_time_text TEXT NOT NULL,
                    difficulty_text TEXT NOT NULL,
                    rating INTEGER NOT NULL CHECK (rating BETWEEN 0 AND 5),
                    source_name TEXT NOT NULL,
                    source_url TEXT,
                    normalized_search_text TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1)),
                    external_id TEXT
                );

                CREATE TABLE recipe_planning_analyses (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    recipe_id TEXT NOT NULL UNIQUE REFERENCES recipes(id) ON DELETE CASCADE,
                    analysis_revision_id TEXT NOT NULL,
                    input_fingerprint TEXT NOT NULL,
                    analysis_version INTEGER NOT NULL CHECK (analysis_version > 0),
                    preparation_minutes INTEGER NOT NULL CHECK (preparation_minutes >= 0),
                    cooking_minutes INTEGER NOT NULL CHECK (cooking_minutes >= 0),
                    rationale TEXT NOT NULL,
                    dinner_suitability TEXT CHECK (dinner_suitability IN ('unknown', 'suitable', 'unsuitable')),
                    dinner_suitability_rationale TEXT NOT NULL DEFAULT '',
                    analyzed_at REAL NOT NULL
                );

                CREATE TABLE recipe_original_documents (
                    recipe_id TEXT PRIMARY KEY REFERENCES recipes(id) ON DELETE CASCADE,
                    data BLOB NOT NULL
                );

                CREATE TABLE categories (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    revision_id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    parent_id TEXT,
                    sort_position INTEGER NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1)),
                    CHECK (parent_id IS NULL OR parent_id <> id)
                );

                CREATE TABLE recipe_categories (
                    recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
                    category_id TEXT NOT NULL,
                    ordinal INTEGER NOT NULL CHECK (ordinal >= 0),
                    PRIMARY KEY (recipe_id, category_id),
                    UNIQUE (recipe_id, ordinal)
                );

                CREATE TABLE recipe_photos (
                    recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
                    ordinal INTEGER NOT NULL CHECK (ordinal >= 0),
                    asset_hash TEXT NOT NULL,
                    caption TEXT NOT NULL,
                    original_filename TEXT,
                    role TEXT NOT NULL CHECK (role IN ('primary', 'additional')),
                    PRIMARY KEY (recipe_id, ordinal)
                );

                CREATE TABLE shopping_items (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    list_id TEXT NOT NULL,
                    batch_id TEXT NOT NULL,
                    recipe_id TEXT,
                    recipe_name_snapshot TEXT,
                    raw_text TEXT NOT NULL,
                    display_text TEXT NOT NULL,
                    normalized_identity TEXT NOT NULL,
                    source_line_index INTEGER,
                    multiplier_text TEXT NOT NULL,
                    aisle TEXT NOT NULL,
                    purchased INTEGER NOT NULL CHECK (purchased IN (0, 1)),
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1))
                );

                CREATE TABLE meals (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    revision_id TEXT NOT NULL,
                    date_key INTEGER NOT NULL,
                    slot TEXT NOT NULL,
                    slot_order INTEGER NOT NULL CHECK (slot_order BETWEEN 0 AND 3),
                    position INTEGER NOT NULL,
                    recipe_id TEXT,
                    recipe_title_snapshot TEXT NOT NULL,
                    multiplier_text TEXT NOT NULL,
                    notes TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1))
                );

                CREATE TABLE aisle_order (
                    position INTEGER PRIMARY KEY CHECK (position >= 0),
                    aisle TEXT NOT NULL UNIQUE
                );

                CREATE TABLE aisle_customizations (
                    aisle TEXT PRIMARY KEY,
                    custom_name TEXT,
                    color TEXT NOT NULL
                );

                CREATE TABLE measurement_decisions (
                    ingredient_identity TEXT PRIMARY KEY,
                    kind TEXT NOT NULL,
                    grams_per_cup_text TEXT,
                    conversion_kind TEXT,
                    milliliters_per_cup_text TEXT,
                    profile_id TEXT
                );

                CREATE TABLE recipe_revisions (
                    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
                    recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
                    revision_id TEXT NOT NULL,
                    recorded_at REAL NOT NULL,
                    source TEXT NOT NULL,
                    payload BLOB NOT NULL,
                    UNIQUE (recipe_id, revision_id)
                );

                CREATE TABLE conflicting_recipes (
                    recipe_id TEXT PRIMARY KEY REFERENCES recipes(id) ON DELETE CASCADE
                );

                CREATE TABLE shopping_batch_ids (
                    id TEXT PRIMARY KEY
                );

                CREATE TABLE import_run_ids (
                    id TEXT PRIMARY KEY
                );

                CREATE TABLE outbox (
                    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
                    mutation_id TEXT NOT NULL UNIQUE,
                    household_id TEXT NOT NULL,
                    entity_kind TEXT NOT NULL,
                    entity_id TEXT NOT NULL,
                    field_group TEXT NOT NULL,
                    payload BLOB NOT NULL,
                    logical_counter INTEGER NOT NULL,
                    device_id TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    schema_version INTEGER NOT NULL
                );

                CREATE TABLE applied_mutations (
                    mutation_id TEXT PRIMARY KEY
                );

                CREATE TABLE winning_versions (
                    entity_kind TEXT NOT NULL,
                    entity_id TEXT NOT NULL,
                    counter INTEGER NOT NULL,
                    device_id TEXT NOT NULL,
                    mutation_id TEXT NOT NULL,
                    PRIMARY KEY (entity_kind, entity_id)
                );

                CREATE TABLE recipe_search_short (
                    recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
                    gram TEXT NOT NULL,
                    PRIMARY KEY (recipe_id, gram)
                );

                CREATE INDEX recipes_by_name
                    ON recipes(is_deleted, name, id);
                CREATE INDEX recipes_by_created_at
                    ON recipes(is_deleted, created_at DESC, id);
                CREATE INDEX recipes_by_rating
                    ON recipes(is_deleted, rating DESC, name, id);
                CREATE INDEX recipes_by_external_id
                    ON recipes(external_id, is_deleted);
                CREATE INDEX recipes_by_normalized_search
                    ON recipes(normalized_search_text);
                CREATE INDEX recipe_categories_by_category
                    ON recipe_categories(category_id, recipe_id);
                CREATE INDEX recipe_photos_by_hash
                    ON recipe_photos(asset_hash);
                CREATE INDEX categories_by_name
                    ON categories(is_deleted, name, id);
                CREATE INDEX shopping_items_visible
                    ON shopping_items(list_id, is_deleted, created_at, id);
                CREATE INDEX shopping_items_by_identity
                    ON shopping_items(normalized_identity, updated_at DESC, id);
                CREATE INDEX shopping_items_by_batch
                    ON shopping_items(batch_id, created_at, id);
                CREATE INDEX meals_by_date
                    ON meals(date_key, is_deleted, slot_order, position, id);
                CREATE INDEX recipe_revisions_by_recipe
                    ON recipe_revisions(recipe_id, recorded_at DESC, revision_id);
                CREATE INDEX outbox_by_entity
                    ON outbox(entity_kind, entity_id, device_id);
                CREATE INDEX outbox_by_mutation
                    ON outbox(mutation_id);
                CREATE INDEX recipe_search_short_by_gram
                    ON recipe_search_short(gram, recipe_id);
                """
            )

            do {
                try database.execute(
                    """
                    CREATE VIRTUAL TABLE recipe_search USING fts5(
                        recipe_id UNINDEXED,
                        name,
                        tokenize='trigram remove_diacritics 1'
                    )
                    """
                )
            } catch {
                throw DomainError.unsupported(
                    "This device's SQLite build does not provide the FTS5 trigram tokenizer required for recipe name search."
                )
            }

            try database.setUserVersion(currentVersion)
        }
    }

    private static func migrateVersionTwoToVersionThree(in database: SQLiteDatabase) throws {
        try database.transaction {
            try database.execute(
                """
                CREATE TABLE IF NOT EXISTS household_members (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    cloud_identity TEXT NOT NULL UNIQUE,
                    name TEXT NOT NULL,
                    updated_at REAL NOT NULL,
                    is_deleted INTEGER NOT NULL CHECK (is_deleted IN (0, 1))
                )
                """
            )
            try database.execute("UPDATE metadata SET schema_version = 3")
            try database.setUserVersion(3)
        }
    }

    private static func migrateVersionThreeToVersionFour(in database: SQLiteDatabase) throws {
        try database.transaction {
            try database.execute(
                """
                CREATE TABLE IF NOT EXISTS recipe_planning_analyses (
                    id TEXT PRIMARY KEY,
                    household_id TEXT NOT NULL REFERENCES household(id),
                    recipe_id TEXT NOT NULL UNIQUE REFERENCES recipes(id) ON DELETE CASCADE,
                    analysis_revision_id TEXT NOT NULL,
                    input_fingerprint TEXT NOT NULL,
                    analysis_version INTEGER NOT NULL CHECK (analysis_version > 0),
                    preparation_minutes INTEGER NOT NULL CHECK (preparation_minutes >= 0),
                    cooking_minutes INTEGER NOT NULL CHECK (cooking_minutes >= 0),
                    rationale TEXT NOT NULL,
                    analyzed_at REAL NOT NULL
                )
                """
            )
            try database.execute("UPDATE metadata SET schema_version = 4")
            try database.setUserVersion(4)
        }
    }

    private static func migrateVersionFourToVersionFive(in database: SQLiteDatabase) throws {
        try database.transaction {
            var columns = Set<String>()
            try database.query("PRAGMA table_info(recipe_planning_analyses)") { statement in
                if let name = statement.text(at: 1) { columns.insert(name) }
            }
            if !columns.contains("dinner_suitability") {
                try database.execute(
                    "ALTER TABLE recipe_planning_analyses ADD COLUMN dinner_suitability TEXT CHECK (dinner_suitability IN ('unknown', 'suitable', 'unsuitable'))"
                )
            }
            if !columns.contains("dinner_suitability_rationale") {
                try database.execute(
                    "ALTER TABLE recipe_planning_analyses ADD COLUMN dinner_suitability_rationale TEXT NOT NULL DEFAULT ''"
                )
            }
            try database.execute("UPDATE metadata SET schema_version = 5")
            try database.setUserVersion(5)
        }
    }

    private static func migrateVersionFiveToVersionSix(in database: SQLiteDatabase) throws {
        try database.transaction {
            try database.execute(
                """
                CREATE TABLE IF NOT EXISTS aisle_customizations (
                    aisle TEXT PRIMARY KEY,
                    custom_name TEXT,
                    color TEXT NOT NULL
                )
                """
            )
            try database.execute("UPDATE metadata SET schema_version = 6")
            try database.setUserVersion(6)
        }
    }

    private static func migrateVersionOneToVersionTwo(in database: SQLiteDatabase) throws {
        try database.transaction {
            var recipes: [(id: String, name: String, isDeleted: Bool)] = []
            try database.query("SELECT id, name, is_deleted FROM recipes") { statement in
                guard let id = statement.text(at: 0), let name = statement.text(at: 1) else {
                    throw DomainError.storage("A recipe search entry is incomplete.")
                }
                recipes.append((id, name, statement.int64(at: 2) != 0))
            }

            try database.execute("DROP TABLE recipe_search")
            do {
                try database.execute(
                    "CREATE VIRTUAL TABLE recipe_search USING fts5(recipe_id UNINDEXED, name, tokenize='trigram remove_diacritics 1')"
                )
            } catch {
                throw DomainError.unsupported(
                    "This device's SQLite build does not provide the FTS5 trigram tokenizer required for recipe name search."
                )
            }
            try database.execute("DELETE FROM recipe_search_short")
            for recipe in recipes {
                let normalized = normalizedRecipeSearchText(recipe.name)
                try database.execute(
                    "UPDATE recipes SET normalized_search_text = ? WHERE id = ?",
                    bind: { statement in
                        try statement.bind(normalized, at: 1)
                        try statement.bind(recipe.id, at: 2)
                    }
                )
                guard !recipe.isDeleted else { continue }
                try database.execute(
                    "INSERT INTO recipe_search(recipe_id, name) VALUES(?, ?)",
                    bind: { statement in
                        try statement.bind(recipe.id, at: 1)
                        try statement.bind(normalized, at: 2)
                    }
                )
                for gram in recipeSearchGrams(normalized) {
                    try database.execute(
                        "INSERT INTO recipe_search_short(recipe_id, gram) VALUES(?, ?)",
                        bind: { statement in
                            try statement.bind(recipe.id, at: 1)
                            try statement.bind(gram, at: 2)
                        }
                    )
                }
            }
            try database.execute("UPDATE metadata SET schema_version = 2")
            try database.setUserVersion(2)
        }
    }

    private static func validate(in database: SQLiteDatabase) throws {
        let requiredColumns: [String: Set<String>] = [
            "metadata": ["singleton", "schema_version", "device_id", "logical_counter"],
            "household": ["id", "name", "default_list_id", "created_at"],
            "household_members": ["id", "household_id", "cloud_identity", "name", "updated_at", "is_deleted"],
            "recipes": [
                "id", "household_id", "revision_id", "name", "description_text", "raw_ingredients",
                "directions", "notes", "nutrition_text", "servings_text", "prep_time_text",
                "cook_time_text", "total_time_text", "difficulty_text", "rating", "source_name",
                "source_url", "normalized_search_text", "created_at", "updated_at", "is_deleted",
                "external_id"
            ],
            "recipe_planning_analyses": [
                "id", "household_id", "recipe_id", "analysis_revision_id", "input_fingerprint",
                "analysis_version", "preparation_minutes", "cooking_minutes", "rationale",
                "dinner_suitability", "dinner_suitability_rationale", "analyzed_at"
            ],
            "recipe_original_documents": ["recipe_id", "data"],
            "categories": [
                "id", "household_id", "revision_id", "name", "parent_id", "sort_position",
                "created_at", "updated_at", "is_deleted"
            ],
            "recipe_categories": ["recipe_id", "category_id", "ordinal"],
            "recipe_photos": ["recipe_id", "ordinal", "asset_hash", "caption", "original_filename", "role"],
            "shopping_items": [
                "id", "household_id", "list_id", "batch_id", "recipe_id", "recipe_name_snapshot",
                "raw_text", "display_text", "normalized_identity", "source_line_index",
                "multiplier_text", "aisle", "purchased", "created_at", "updated_at", "is_deleted"
            ],
            "meals": [
                "id", "household_id", "revision_id", "date_key", "slot", "slot_order", "position",
                "recipe_id", "recipe_title_snapshot", "multiplier_text", "notes", "created_at",
                "updated_at", "is_deleted"
            ],
            "aisle_order": ["position", "aisle"],
            "aisle_customizations": ["aisle", "custom_name", "color"],
            "measurement_decisions": [
                "ingredient_identity", "kind", "grams_per_cup_text", "conversion_kind",
                "milliliters_per_cup_text", "profile_id"
            ],
            "recipe_revisions": ["sequence", "recipe_id", "revision_id", "recorded_at", "source", "payload"],
            "conflicting_recipes": ["recipe_id"],
            "shopping_batch_ids": ["id"],
            "import_run_ids": ["id"],
            "outbox": [
                "sequence", "mutation_id", "household_id", "entity_kind", "entity_id", "field_group",
                "payload", "logical_counter", "device_id", "created_at", "schema_version"
            ],
            "applied_mutations": ["mutation_id"],
            "winning_versions": ["entity_kind", "entity_id", "counter", "device_id", "mutation_id"],
            "recipe_search_short": ["recipe_id", "gram"],
            "recipe_search": ["recipe_id", "name"]
        ]

        for (table, expected) in requiredColumns {
            var actual = Set<String>()
            try database.query("PRAGMA table_info(\"\(table)\")") { statement in
                if let name = statement.text(at: 1) { actual.insert(name) }
            }
            guard expected.isSubset(of: actual) else {
                throw DomainError.storage("The local database has an incomplete or incompatible \(table) table.")
            }
        }

        do {
            _ = try database.scalarInt64(
                "SELECT count(*) FROM recipe_search WHERE recipe_search MATCH 'saffron'"
            )
        } catch {
            throw DomainError.unsupported(
                "This device's SQLite build cannot query the FTS5 trigram recipe-search index."
            )
        }
    }
}
