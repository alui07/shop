#!/bin/sh
# Flyway migration lint (slice 6b, M10). Runs in the k8s-tools image with the repository read-only; git is used for reading only.
# Usage: migration-lint.sh lint   check the repository in the current directory against `git merge-base HEAD $MIGRATION_BASE`
#        migration-lint.sh test   run the cases against temporary repositories under build/
set -u
here=$(dirname "$0")
resources_dir=services/api/src/main/resources
db_dir=$resources_dir/db
migration_dir=$db_dir/migration
java_dir=services/api/src/main/java
contract_awk=$here/migration-lint-contract.awk

git_read() { git -c core.quotepath=false -c 'safe.directory=*' "$@"; }
strip_zeros() { sed 's/^0*\([0-9]\)/\1/'; }
strip_cr() { tr -d '\r'; }
# Lines mentioning flyway or locations, plus the lines indented deeper below each (a YAML block's keys).
flyway_lines() {
	tr -d '\r' | awk '
		function indent(s) { match(s, /^[ \t]*/); return RLENGTH }
		{
			if (block >= 0 && $0 !~ /^[ \t]*$/ && indent($0) > block) { print; next }
			if (tolower($0) ~ /flyway|locations/) { print; block = indent($0); next }
			block = -1
		}
		BEGIN { block = -1 }'
}

lint() {
	status=0
	fail() { echo "migration-lint: $1" >&2; status=1; }
	# reject_new_matches PATTERN DIR: fails for each line matching PATTERN under DIR that its file at the base did not have.
	reject_new_matches() {
		[ -d "$2" ] || return 0
		grep -rIlF -- "$1" "$2" 2>/dev/null | while IFS= read -r match_path; do
			git_read show "$base:$match_path" 2>/dev/null | grep -F -- "$1" > "$tmp/match.base" || true
			grep -F -- "$1" "$match_path" | while IFS= read -r match_line; do
				grep -qxF -- "$match_line" "$tmp/match.base" || { echo "$match_path"; break; }
			done
		done > "$tmp/match.bad"
		while IFS= read -r match_path; do fail "$match_path: '$1' is not in the base; Flyway settings must not be added through $2"; done < "$tmp/match.bad"
	}
	base_ref=${MIGRATION_BASE:-origin/main}
	git_read rev-parse --verify --quiet "$base_ref^{commit}" >/dev/null || { echo "migration-lint: base ref '$base_ref' not found; fetch it (git fetch origin main) or set MIGRATION_BASE" >&2; return 1; }
	base=$(git_read merge-base HEAD "$base_ref") || { echo "migration-lint: no merge base between HEAD and '$base_ref'; check out the full history" >&2; return 1; }
	tmp=$(mktemp -d) || return 1
	trap 'rm -rf "$tmp"' EXIT
	git_read ls-tree -r --name-only "$base" -- "$db_dir" | sort > "$tmp/base.lst"
	[ ! -d "$db_dir" ] || find "$db_dir" \( -type f -o -type l \) | sort > "$tmp/work.lst"
	[ -f "$tmp/work.lst" ] || : > "$tmp/work.lst"
	grep -vxFf "$tmp/base.lst" "$tmp/work.lst" > "$tmp/new.lst" || true

	# Files at the base: V* stay byte-identical in the working tree (no edit, delete or rename).
	while IFS= read -r path; do
		case ${path##*/} in V*) ;; *) continue ;; esac
		[ -f "$path" ] && [ ! -L "$path" ] || { fail "$path exists at the base and is missing or not a regular file in the working tree"; continue; }
		git_read cat-file blob "$base:$path" | cmp -s - "$path" || fail "$path exists at the base and its content changed in the working tree"
	done < "$tmp/base.lst"
	sed -n 's|.*/V\([0-9][0-9]*\)__[^/]*$|\1|p' "$tmp/base.lst" | strip_zeros | sort -n > "$tmp/base-versions"
	highest=$(tail -n 1 "$tmp/base-versions")
	highest=${highest:-0}

	# Every file in the working tree: no Flyway-looking file outside db/migration, no undo or baseline migrations, no symlinks.
	while IFS= read -r path; do
		name=${path##*/}
		[ ! -L "$path" ] || fail "$path is a symbolic link"
		case $name in
		[VUB][0-9]* | [VUB]*.sql) ;;
		*) continue ;;
		esac
		case $path in
		"$migration_dir"/*) case $name in [UB]*) fail "$path: undo and baseline migrations are not allowed" ;; esac ;;
		*) fail "$path: V*, U* and B* files belong in $migration_dir only" ;;
		esac
	done < "$tmp/work.lst"

	# New migrations: V<n>__<name>.sql with n above the base's highest, no repeated n, contract rules.
	: > "$tmp/new-versions"
	while IFS= read -r path; do
		name=${path##*/}
		case $path in "$migration_dir"/*) ;; *) continue ;; esac
		case $name in V*) ;; *) continue ;; esac
		printf '%s\n' "$name" | grep -qE '^V[0-9]+__.+\.sql$' || { fail "$path does not match V<n>__<name>.sql"; continue; }
		version=$(printf '%s\n' "$name" | sed 's/^V\([0-9][0-9]*\)__.*/\1/' | strip_zeros)
		[ "$version" -gt "$highest" ] 2>/dev/null || fail "$path: version $version is not above the base's highest, $highest"
		printf '%s\n' "$version" >> "$tmp/new-versions"
		rules=$(awk -f "$contract_awk" "$path" | tr '\n' ';')
		[ -n "$rules" ] || continue
		sed -n 's/^[[:space:]]*--[[:space:]]*contract:[[:space:]]*expanded in V\([0-9][0-9]*\)[[:space:]]*$/\1/p' "$path" | strip_cr | strip_zeros > "$tmp/claimed"
		valid=0
		while IFS= read -r claimed; do
			grep -qxF "$claimed" "$tmp/base-versions" && valid=1
		done < "$tmp/claimed"
		[ $valid -eq 1 ] || fail "$path: contract change (${rules%;}) needs a line '-- contract: expanded in V<m>' naming a migration that exists at the base"
	done < "$tmp/new.lst"
	repeated=$(sort -n "$tmp/new-versions" | uniq -d | tr '\n' ' ')
	[ -z "$repeated" ] || fail "new migrations repeat the version(s): $repeated"

	# Java migrations bypass the file rules above.
	[ ! -d "$java_dir" ] || find "$java_dir" -name '*.java' -exec grep -l 'JavaMigration' {} + > "$tmp/java.lst" 2>/dev/null || true
	[ ! -s "$tmp/java.lst" ] || while IFS= read -r path; do fail "$path references JavaMigration; migrations are SQL files in $migration_dir"; done < "$tmp/java.lst"

	# Flyway lines in application config must match the base.
	{ git_read ls-tree --name-only "$base" -- "$resources_dir/"; find "$resources_dir" -maxdepth 1 -type f 2>/dev/null; } | sort -u > "$tmp/config.lst"
	while IFS= read -r path; do
		case ${path##*/} in application*.y*ml | application*.properties) ;; *) continue ;; esac
		git_read show "$base:$path" 2>/dev/null | flyway_lines | strip_cr > "$tmp/flyway.base" || true
		{ [ ! -f "$path" ] || flyway_lines < "$path" | strip_cr; } > "$tmp/flyway.work" || true
		cmp -s "$tmp/flyway.base" "$tmp/flyway.work" || fail "$path: a 'flyway' or 'locations' line differs from the base; Flyway configuration must not change"
	done < "$tmp/config.lst"

	# Flyway settings through the environment or a customizer bypass the config check above.
	reject_new_matches 'SPRING_FLYWAY_' deploy/k8s
	reject_new_matches 'FlywayConfigurationCustomizer' "$java_dir"

	[ $status -ne 0 ] || echo "migration-lint: ok (base $base, highest version $highest)"
	return $status
}

# ---- test mode: temporary git repositories under build/ ----

commit_all() { git add -A && git -c user.name=t -c user.email=t@example.invalid commit -q -m "$1"; }
put() { mkdir -p "$(dirname "$1")" && cat > "$1"; }

# new_repo DIR HIGHEST: a repository on branch main with V1..V<HIGHEST>, a seed file, an application.yaml and a plain Java class.
new_repo() {
	mkdir -p "$1" && cd "$1" || return 1
	git init -q -b main
	n=1
	while [ $n -le "$2" ]; do
		printf 'CREATE TABLE t%s (id bigint PRIMARY KEY);\n' "$n" | put "$migration_dir/V${n}__t$n.sql"
		n=$((n + 1))
	done
	echo "INSERT INTO t1 VALUES (1);" | put "$db_dir/seed/R__seed.sql"
	printf 'spring:\n  flyway:\n    locations: classpath:db/migration\n' | put "$resources_dir/application.yaml"
	echo "class Plain {}" | put "$java_dir/dev/Plain.java"
	commit_all base
}

expect_total=0
expect_failed=0
# check_case NAME VERDICT TEXT HIGHEST: runs the function case_NAME in a fresh repository, then the lint; a fail verdict also needs TEXT in the output.
check_case() {
	name=$1 verdict=$2 text=$3 highest=${4:-10}
	expect_total=$((expect_total + 1))
	repo=$root/$name
	out=$( (new_repo "$repo" "$highest" && "case_$name") 2>&1 ) || { echo "FAIL $name: setup error: $out" >&2; expect_failed=$((expect_failed + 1)); return; }
	base_ref=main
	[ ! -f "$repo/.base-ref" ] || base_ref=$(cat "$repo/.base-ref")
	code=0
	out=$(cd "$repo" && MIGRATION_BASE=$base_ref sh "$self" lint 2>&1) || code=$?
	if [ "$verdict" = pass ]; then
		[ $code -eq 0 ] || { echo "FAIL $name: expected a pass, got ($code): $out" >&2; expect_failed=$((expect_failed + 1)); return; }
	else
		[ $code -ne 0 ] || { echo "FAIL $name: expected a failure, the lint passed" >&2; expect_failed=$((expect_failed + 1)); return; }
		printf '%s\n' "$out" | grep -qF -- "$text" || { echo "FAIL $name: expected '$text' in: $out" >&2; expect_failed=$((expect_failed + 1)); return; }
	fi
	echo "ok   $name ($verdict)"
}
new_sql() { put "$migration_dir/$1"; }

case_clean_tree() { :; }
case_new_valid() { echo "ALTER TABLE t1 ADD COLUMN note text;" | new_sql V11__note.sql; }
case_edited_v1() { echo "-- edit" >> "$migration_dir/V1__t1.sql"; }
case_edited_v1_trailing_newline() { printf '\n' >> "$migration_dir/V1__t1.sql"; }
case_edited_v1_committed() { git checkout -q -b feature && echo "-- edit" >> "$migration_dir/V1__t1.sql" && commit_all edit; }
case_edit_committed_then_restored() { case_edited_v1_committed && git show "main:$migration_dir/V1__t1.sql" > "$migration_dir/V1__t1.sql"; }
case_deleted_v2() { rm "$migration_dir/V2__t2.sql"; }
case_renamed_file() { mv "$migration_dir/V3__t3.sql" "$migration_dir/V3__t3_renamed.sql"; }
case_renamed_to_new_version() { mv "$migration_dir/V3__t3.sql" "$migration_dir/V11__t3.sql"; }
case_lower_version() { echo "SELECT 1;" | new_sql V5__late.sql; }
case_lexically_higher_version() { echo "SELECT 1;" | new_sql V2a__late.sql; echo "SELECT 1;" | new_sql V9__late.sql; }
case_repeated_new_version() { echo "SELECT 1;" | new_sql V11__a.sql; echo "SELECT 2;" | new_sql V11__b.sql; }
case_v9_to_v10() { echo "SELECT 1;" | new_sql V10__next.sql; }
case_bad_new_name() { echo "SELECT 1;" | new_sql V11_one_underscore.sql; }
case_subdirectory_base_edit() { echo "SELECT 1;" | new_sql sub/V11__s.sql && commit_all sub && echo "-- edit" >> "$migration_dir/sub/V11__s.sql"; }
case_subdirectory_new_file() { echo "SELECT 1;" | new_sql sub/V11__s.sql; }
case_seed_version_file() { echo "SELECT 1;" | put "$db_dir/seed/V11__x.sql"; }
case_undo_file() { echo "SELECT 1;" | new_sql U11__x.sql; }
case_baseline_file() { echo "SELECT 1;" | new_sql B11__x.sql; }
case_seed_edit() { echo "-- edit" >> "$db_dir/seed/R__seed.sql"; }
case_symlink() { ln -s V1__t1.sql "$migration_dir/link"; }
case_java_extends() { printf 'public class M extends BaseJavaMigration {}\n' | put "$java_dir/dev/M.java"; }
case_java_implements() { printf 'public class M implements\n    JavaMigration {}\n' | put "$java_dir/dev/M.java"; }
case_locations_edit() { sed -i 's|classpath:db/migration|classpath:db/migration,classpath:db/seed|' "$resources_dir/application.yaml"; }
case_locations_new_profile_file() { printf 'spring:\n  flyway:\n    locations: classpath:other\n' | put "$resources_dir/application-x.yaml"; }
case_locations_deleted() { sed -i '/locations/d' "$resources_dir/application.yaml"; }
case_flyway_line_edit() { printf 'spring:\n  flyway:\n    locations: classpath:db/migration\n    baseline-on-migrate: true\n' | put "$resources_dir/application.yaml"; }
case_flyway_url_added() { printf 'spring:\n  flyway:\n    locations: classpath:db/migration\n    url: jdbc:other\n' | put "$resources_dir/application.yaml"; }
case_flyway_property_in_profile_file() { echo 'spring.flyway.clean-disabled=false' | put "$resources_dir/application-x.properties"; }
case_flyway_env_var_in_deploy() { printf 'env:\n  - name: SPRING_FLYWAY_LOCATIONS\n    value: x\n' | put deploy/k8s/base/api.yaml; }
case_flyway_env_var_in_base() { printf 'env:\n  - name: SPRING_FLYWAY_LOCATIONS\n    value: x\n' | put deploy/k8s/base/api.yaml && commit_all env && git checkout -q -b feature && echo "# note" >> deploy/k8s/base/api.yaml; }
case_flyway_customizer() { printf 'class C implements FlywayConfigurationCustomizer {}\n' | put "$java_dir/dev/C.java"; }
case_missing_base_ref() { echo nosuchref > .base-ref; }
case_drop_without_line() { echo "DROP TABLE t1;" | new_sql V11__d.sql; }
case_drop_with_line() { printf -- '-- contract: expanded in V7\nDROP TABLE t1;\n' | new_sql V11__d.sql; }
case_drop_with_line_zero_padded() { printf -- '  --   contract:   expanded in V007  \nDROP TABLE t1;\n' | new_sql V11__d.sql; }
case_drop_line_missing_version() { printf -- '-- contract: expanded in V99\nDROP TABLE t1;\n' | new_sql V11__d.sql; }
case_drop_line_names_itself() { printf -- '-- contract: expanded in V11\nDROP TABLE t1;\n' | new_sql V11__d.sql; }
case_drop_line_malformed() { printf -- '-- contract: expanded in v7\nDROP TABLE t1;\n' | new_sql V11__d.sql; }
case_drop_column_lowercase() { echo "alter table t1 drop column id;" | new_sql V11__d.sql; }
case_drop_multi_line() { printf 'DROP\n   TABLE t1;\n' | new_sql V11__d.sql; }
case_rename_column() { echo "ALTER TABLE t1 RENAME COLUMN id TO key;" | new_sql V11__r.sql; }
case_rename_table() { echo "ALTER TABLE t1 RENAME TO t1_old;" | new_sql V11__r.sql; }
case_set_not_null() { echo "ALTER TABLE t1 ALTER COLUMN id SET NOT NULL;" | new_sql V11__s.sql; }
case_alter_type() { echo "ALTER TABLE t1 ALTER COLUMN id TYPE int;" | new_sql V11__a.sql; }
case_alter_set_data_type() { echo "ALTER TABLE t1 ALTER id SET DATA TYPE int;" | new_sql V11__a.sql; }
case_alter_multi_line() { printf 'ALTER TABLE t1\n  ALTER COLUMN id\n  TYPE int;\n' | new_sql V11__a.sql; }
case_string_dash_then_drop() { echo "SELECT '--'; DROP TABLE orders;" | new_sql V11__s.sql; }
case_line_comment_drop() { printf -- '-- DROP TABLE t1;\nSELECT 1;\n' | new_sql V11__c.sql; }
case_block_comment_drop() { echo "/* DROP TABLE t1; */ SELECT 1;" | new_sql V11__c.sql; }
case_block_comment_multi_line() { printf '/*\n DROP TABLE t1;\n RENAME\n*/\nSELECT 1;\n' | new_sql V11__c.sql; }
case_drop_in_trailing_comment() { echo "SELECT 1; -- DROP TABLE t1" | new_sql V11__c.sql; }
case_drop_without_column_keyword() { echo "ALTER TABLE t1 DROP id;" | new_sql V11__d.sql; }
case_drop_if_exists() { echo "ALTER TABLE t1 DROP COLUMN IF EXISTS id;" | new_sql V11__d.sql; }
case_drop_if_exists_without_column() { echo "ALTER TABLE t1 DROP IF EXISTS id;" | new_sql V11__d.sql; }
case_drop_materialized_view() { echo "DROP MATERIALIZED VIEW mv;" | new_sql V11__d.sql; }
case_drop_sequence() { echo "DROP SEQUENCE s;" | new_sql V11__d.sql; }
case_drop_function() { echo "DROP FUNCTION f();" | new_sql V11__d.sql; }
case_drop_identity() { echo "ALTER TABLE t1 ALTER COLUMN id DROP IDENTITY;" | new_sql V11__n.sql; }
case_drop_expression() { echo "ALTER TABLE t1 ALTER COLUMN id DROP EXPRESSION;" | new_sql V11__n.sql; }
case_drop_column_named_identity() { echo "ALTER TABLE t1 DROP identity;" | new_sql V11__d.sql; }
case_drop_column_named_expression() { echo "alter table t1 drop expression;" | new_sql V11__d.sql; }
case_drop_column_named_default() { printf 'ALTER TABLE t1\n  DROP\n  default;\n' | new_sql V11__d.sql; }
case_drop_column_named_identity_if_exists() { echo "ALTER TABLE t1 DROP IF EXISTS identity;" | new_sql V11__d.sql; }
case_drop_not_null_multi_line() { printf 'ALTER TABLE t1\n  ALTER COLUMN id DROP\n  NOT NULL;\n' | new_sql V11__n.sql; }
case_drop_not_null() { echo "ALTER TABLE t1 ALTER COLUMN id DROP NOT NULL;" | new_sql V11__n.sql; }
case_drop_default() { echo "ALTER TABLE t1 ALTER COLUMN id DROP DEFAULT;" | new_sql V11__n.sql; }
case_set_default() { echo "ALTER TABLE t1 ALTER COLUMN id SET DEFAULT 0;" | new_sql V11__n.sql; }
case_add_nullable() { echo "ALTER TABLE t1 ADD COLUMN note text;" | new_sql V11__n.sql; }
case_add_not_null_with_default() { echo "ALTER TABLE t1 ADD COLUMN note int NOT NULL DEFAULT 0;" | new_sql V11__n.sql; }
case_add_not_null_default_first() { echo "ALTER TABLE t1 ADD COLUMN note int DEFAULT 0 NOT NULL;" | new_sql V11__n.sql; }
case_add_not_null_without_default() { echo "ALTER TABLE t1 ADD COLUMN note int NOT NULL;" | new_sql V11__n.sql; }
case_add_without_column_keyword() { echo "ALTER TABLE t1 ADD note int NOT NULL;" | new_sql V11__n.sql; }
case_add_multi_line() { printf 'ALTER TABLE t1\n  ADD COLUMN note int\n    NOT NULL;\n' | new_sql V11__n.sql; }
case_add_second_clause_without_default() { echo "ALTER TABLE t1 ADD a int NOT NULL DEFAULT 1, ADD b int NOT NULL;" | new_sql V11__n.sql; }
case_add_two_clauses_with_defaults() { echo "ALTER TABLE t1 ADD a int NOT NULL DEFAULT 1, ADD COLUMN b text;" | new_sql V11__n.sql; }
case_add_default_with_comma_string() { echo "ALTER TABLE t1 ADD a text NOT NULL DEFAULT 'x,y';" | new_sql V11__n.sql; }
case_add_default_in_parentheses() { echo "ALTER TABLE t1 ADD a int NOT NULL DEFAULT (1 + 2);" | new_sql V11__n.sql; }
case_add_check_with_inner_not_null() { echo "ALTER TABLE t1 ADD a int CHECK (a IS NOT NULL);" | new_sql V11__n.sql; }
case_add_constraint_not_valid() { echo "ALTER TABLE t1 ADD CONSTRAINT c CHECK (id > 0) NOT VALID;" | new_sql V11__n.sql; }
case_add_if_not_exists() { echo "ALTER TABLE t1 ADD COLUMN IF NOT EXISTS note int;" | new_sql V11__n.sql; }
case_address_word() { echo "UPDATE t1 SET address = 'x';" | new_sql V11__n.sql; }

run_tests() {
	self=$(cd "$here" && pwd)/migration-lint.sh
	base_dir=$(pwd)
	root=$(mktemp -d "$base_dir/build/migration-lint-test.XXXXXX") || return 1
	trap 'rm -rf "$root"' EXIT
	check_case clean_tree pass ""
	check_case new_valid pass ""
	check_case edited_v1 fail "V1__t1.sql exists at the base and its content changed"
	check_case edited_v1_trailing_newline fail "V1__t1.sql exists at the base and its content changed"
	check_case edited_v1_committed fail "V1__t1.sql exists at the base and its content changed"
	check_case edit_committed_then_restored pass ""
	check_case deleted_v2 fail "V2__t2.sql exists at the base and is missing"
	check_case renamed_file fail "V3__t3.sql exists at the base and is missing"
	check_case renamed_to_new_version fail "V3__t3.sql exists at the base and is missing"
	check_case lower_version fail "version 5 is not above the base's highest, 10"
	check_case lexically_higher_version fail "version 9 is not above the base's highest, 10"
	check_case repeated_new_version fail "repeat the version(s): 11"
	check_case v9_to_v10 pass "" 9
	check_case bad_new_name fail "does not match V<n>__<name>.sql"
	check_case subdirectory_base_edit fail "sub/V11__s.sql exists at the base and its content changed"
	check_case subdirectory_new_file pass ""
	check_case seed_version_file fail "belong in $migration_dir only"
	check_case undo_file fail "undo and baseline migrations are not allowed"
	check_case baseline_file fail "undo and baseline migrations are not allowed"
	check_case seed_edit pass ""
	check_case symlink fail "is a symbolic link"
	check_case java_extends fail "references JavaMigration"
	check_case java_implements fail "references JavaMigration"
	check_case locations_edit fail "a 'flyway' or 'locations' line differs from the base"
	check_case locations_new_profile_file fail "application-x.yaml: a 'flyway' or 'locations' line differs"
	check_case locations_deleted fail "a 'flyway' or 'locations' line differs from the base"
	check_case flyway_line_edit fail "a 'flyway' or 'locations' line differs from the base"
	check_case flyway_url_added fail "a 'flyway' or 'locations' line differs from the base"
	check_case flyway_property_in_profile_file fail "application-x.properties: a 'flyway' or 'locations' line differs"
	check_case flyway_env_var_in_deploy fail "deploy/k8s/base/api.yaml: 'SPRING_FLYWAY_' is not in the base"
	check_case flyway_env_var_in_base pass ""
	check_case flyway_customizer fail "C.java: 'FlywayConfigurationCustomizer' is not in the base"
	check_case missing_base_ref fail "base ref 'nosuchref' not found"
	check_case drop_without_line fail "contract change (DROP) needs a line"
	check_case drop_with_line pass ""
	check_case drop_with_line_zero_padded pass ""
	check_case drop_line_missing_version fail "needs a line '-- contract: expanded in V<m>'"
	check_case drop_line_names_itself fail "needs a line '-- contract: expanded in V<m>'"
	check_case drop_line_malformed fail "needs a line '-- contract: expanded in V<m>'"
	check_case drop_column_lowercase fail "contract change (DROP)"
	check_case drop_multi_line fail "contract change (DROP)"
	check_case rename_column fail "contract change (RENAME)"
	check_case rename_table fail "contract change (RENAME)"
	check_case set_not_null fail "SET NOT NULL"
	check_case alter_type fail "ALTER COLUMN TYPE"
	check_case alter_set_data_type fail "ALTER COLUMN TYPE"
	check_case alter_multi_line fail "ALTER COLUMN TYPE"
	check_case string_dash_then_drop fail "contract change (DROP)"
	check_case line_comment_drop pass ""
	check_case block_comment_drop pass ""
	check_case block_comment_multi_line pass ""
	check_case drop_in_trailing_comment fail "contract change (DROP)"
	check_case drop_without_column_keyword fail "contract change (DROP)"
	check_case drop_if_exists fail "contract change (DROP)"
	check_case drop_if_exists_without_column fail "contract change (DROP)"
	check_case drop_materialized_view fail "contract change (DROP)"
	check_case drop_sequence fail "contract change (DROP)"
	check_case drop_function fail "contract change (DROP)"
	check_case drop_identity pass ""
	check_case drop_expression pass ""
	check_case drop_column_named_identity fail "contract change (DROP)"
	check_case drop_column_named_expression fail "contract change (DROP)"
	check_case drop_column_named_default fail "contract change (DROP)"
	check_case drop_column_named_identity_if_exists fail "contract change (DROP)"
	check_case drop_not_null_multi_line pass ""
	check_case drop_not_null pass ""
	check_case drop_default pass ""
	check_case set_default pass ""
	check_case add_nullable pass ""
	check_case add_not_null_with_default pass ""
	check_case add_not_null_default_first pass ""
	check_case add_not_null_without_default fail "ADD COLUMN NOT NULL without DEFAULT"
	check_case add_without_column_keyword fail "ADD COLUMN NOT NULL without DEFAULT"
	check_case add_multi_line fail "ADD COLUMN NOT NULL without DEFAULT"
	check_case add_second_clause_without_default fail "ADD COLUMN NOT NULL without DEFAULT"
	check_case add_two_clauses_with_defaults pass ""
	check_case add_default_with_comma_string pass ""
	check_case add_default_in_parentheses pass ""
	check_case add_check_with_inner_not_null pass ""
	check_case add_constraint_not_valid pass ""
	check_case add_if_not_exists pass ""
	check_case address_word pass ""
	if [ $expect_failed -ne 0 ]; then echo "migration-lint-test: $expect_failed of $expect_total cases failed" >&2; return 1; fi
	echo "migration-lint-test: $expect_total cases ok"
}

case ${1:-} in
lint) lint ;;
test) run_tests ;;
*) echo "usage: $0 lint|test" >&2; exit 2 ;;
esac
