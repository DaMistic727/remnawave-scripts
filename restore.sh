#!/bin/bash

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${GREEN}====================================================${NC}"
echo -e "${GREEN}   Welcome to Remnawave Backup Restore Script${NC}"
echo -e "${GREEN}====================================================${NC}"
echo -e "${BLUE}This script will restore your Remnawave backup.${NC}"
echo

prompt_input() {
    local prompt="$1"
    local var_name="$2"
    local default="$3"
    local input=""
    echo -ne "${prompt} [${default}]: "
    IFS= read -r input
    # printf -v, not eval: quotes, $ and backticks in a password stay literal
    printf -v "$var_name" '%s' "${input:-$default}"
}

# Read a literal .env assignment without evaluating the file as shell code.
env_file_value() {
    local file="$1" key="$2" value="" line result="" rest found=false slash='\'
    local assignment='^[[:blank:]]*(export[[:blank:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:blank:]]*[=:][[:blank:]]*(.*)$'
    local single="^'(([^'\\\\]|\\\\.)*)'[[:blank:]]*(#.*)?$"
    local double='^"(([^"\\]|\\.)*)"[[:blank:]]*(#.*)?$'
    local escape='^([^\\]*)\\(.)(.*)$'

    if [ -f "$file" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            line=${line%$'\r'}
            if [[ "$line" =~ $assignment ]] && [ "${BASH_REMATCH[2]}" = "$key" ]; then
                value=${BASH_REMATCH[3]}
                found=true
            fi
        done < "$file"
    fi

    if [ "$found" = false ]; then
        printf '%s' "${3-}"
        return 0
    fi
    if [[ "$value" =~ $single ]]; then
        value=${BASH_REMATCH[1]}
        value=${value//\\\'/\'}
    elif [[ "$value" =~ $double ]]; then
        rest=${BASH_REMATCH[1]}
        while [[ "$rest" =~ $escape ]]; do
            result+=${BASH_REMATCH[1]}
            case "${BASH_REMATCH[2]}" in
                n) result+=$'\n' ;;
                r) result+=$'\r' ;;
                t) result+=$'\t' ;;
                '"'|'\') result+=${BASH_REMATCH[2]} ;;
                *) result+="$slash${BASH_REMATCH[2]}" ;;
            esac
            rest=${BASH_REMATCH[3]}
        done
        value=$result$rest
    elif [[ "$value" != \"* && "$value" != \'* ]]; then
        value=${value%%[[:blank:]]#*}
        value=${value%"${value##*[![:blank:]]}"}
    fi
    printf '%s' "$value"
}

echo -e "${YELLOW}📍 Specify the directory where to restore the backup:${NC}"
echo -e "${BLUE}  1) /root/remnawave${NC}"
echo -e "${BLUE}  2) /opt/remnawave${NC}"
echo -e "${BLUE}  3) Enter manually${NC}"
echo -ne "Choose an option (1-3) [2]: "
read choice
choice=${choice:-2}

case $choice in
    1) RESTORE_PATH="/root/remnawave" ;;
    2) RESTORE_PATH="/opt/remnawave" ;;
    3) prompt_input "${YELLOW}Enter the path manually${NC}" RESTORE_PATH "" ;;
    *) RESTORE_PATH="/opt/remnawave" ;;
esac

echo -e "${YELLOW}📦 Specify the path to the backup archive (.tar.gz):${NC}"
echo -e "${BLUE}Example: /tmp/backup_20250401_112710.tar.gz${NC}"
prompt_input "${BLUE}Enter the path${NC}" BACKUP_ARCHIVE ""

echo -e "${BLUE}Checking archive path: $BACKUP_ARCHIVE${NC}"
if [ -z "$BACKUP_ARCHIVE" ] || [ ! -f "$BACKUP_ARCHIVE" ]; then
    echo -e "${RED}✖ Error: Backup archive not found at '$BACKUP_ARCHIVE'${NC}"
    exit 1
fi

# This script understands archives made by remnawave-backup.sh: db_backup.sql
# (optionally .gz) next to docker-compose.yml at the archive root. Backups made
# by remnawave.sh (one top-level directory with database.sql) are restored with
# `remnawave restore` — anything else is refused instead of "succeeding" blindly.
ARCHIVE_LIST=$(tar -tzf "$BACKUP_ARCHIVE" 2>/dev/null) || {
    echo -e "${RED}✖ Error: '$BACKUP_ARCHIVE' is not a readable .tar.gz archive${NC}"
    exit 1
}
DB_MEMBER=$(printf '%s\n' "$ARCHIVE_LIST" | grep -E '^(\./)?db_backup\.sql(\.gz)?$' | head -1)
if [ -z "$DB_MEMBER" ]; then
    if printf '%s\n' "$ARCHIVE_LIST" | grep -qE '^[^/]+/(database\.sql|backup-metadata\.json)$'; then
        echo -e "${RED}✖ Error: this archive was created by remnawave.sh, not by remnawave-backup.sh${NC}"
        echo -e "${BLUE}Restore it with: ${YELLOW}sudo remnawave restore --file $BACKUP_ARCHIVE${NC}"
    else
        echo -e "${RED}✖ Error: unrecognised archive layout (no db_backup.sql at the archive root)${NC}"
    fi
    exit 1
fi

echo -e "${YELLOW}🔧 Choose restore mode:${NC}"
echo -e "${BLUE}  1) Full restore (replace all files and database)${NC}"
echo -e "${BLUE}  2) Restore only database (keep existing files)${NC}"
echo -ne "Choose an option (1-2) [1]: "
read mode
mode=${mode:-1}

case "$mode" in
    1) echo -e "${YELLOW}⚠ This will overwrite configuration files in $RESTORE_PATH and replace its database.${NC}" ;;
    2) echo -e "${YELLOW}⚠ This will replace the database for the installation at $RESTORE_PATH.${NC}" ;;
    *) echo -e "${RED}✖ Invalid restore mode${NC}"; exit 1 ;;
esac
echo -ne "${BLUE}Do you want to proceed? (y/N): ${NC}"
if ! IFS= read -r confirm || [[ ! "$confirm" =~ ^[Yy]$ ]]; then
    echo -e "${RED}✖ Restore aborted by user${NC}"
    exit 1
fi

mkdir -p "$RESTORE_PATH" || { echo -e "${RED}✖ Error: Could not create directory $RESTORE_PATH${NC}"; exit 1; }

if ! command -v docker >/dev/null 2>&1; then
    echo -e "${YELLOW}⚠ Docker not found. Installing Docker...${NC}"
    curl -fsSL https://get.docker.com | sh
    if [ $? -ne 0 ]; then
        echo -e "${RED}✖ Error: Failed to install Docker${NC}"
        exit 1
    fi
    systemctl start docker
    systemctl enable docker
fi

if ! docker compose version >/dev/null 2>&1; then
    echo -e "${RED}✖ Error: Docker Compose V2 (docker compose) is required but not found.${NC}"
    echo -e "${BLUE}Please ensure you have a recent version of Docker installed.${NC}"
    exit 1
fi

# Keep the dump and previous copies outside the live tree. Apply only files
# present in the archive, so local files omitted from a backup stay in place.
RESTORE_PATH=$(cd "$RESTORE_PATH" && pwd -P) || exit 1
[ "$RESTORE_PATH" != / ] || exit 1
RESTORE_WORK=$(mktemp -d "${RESTORE_PATH%/}.restore.XXXXXX") || exit 1
RESTORE_STAGE="$RESTORE_WORK/archive"
RESTORE_JOURNAL="$RESTORE_WORK/previous"
APPLIED_FILES=()
SAVED_FILES=()
SERVICES_STOPPED=false
DB_CHANGED=false
NEW_PROJECT_STARTED=false
APP_START_ATTEMPTED=false

apply_restore_files() {
    local source="$1" rel destination item
    for item in "$source"/* "$source"/.[!.]* "$source"/..?*; do
        [ -e "$item" ] || [ -L "$item" ] || continue
        rel=${item#"$RESTORE_STAGE"/}
        destination="$RESTORE_PATH/$rel"
        if [ -d "$item" ] && [ ! -L "$item" ] && [ -d "$destination" ] && [ ! -L "$destination" ]; then
            apply_restore_files "$item" || return 1
            continue
        fi
        if [ -e "$destination" ] || [ -L "$destination" ]; then
            mkdir -p -- "$(dirname "$RESTORE_JOURNAL/$rel")" || return 1
            mv -- "$destination" "$RESTORE_JOURNAL/$rel" || return 1
            SAVED_FILES+=("$rel")
        fi
        mv -- "$item" "$destination" || return 1
        APPLIED_FILES+=("$rel")
    done
    return 0
}

revert_restore_files() {
    local i failed=0
    for ((i=${#APPLIED_FILES[@]}-1; i>=0; i--)); do
        rm -rf -- "${RESTORE_PATH:?}/${APPLIED_FILES[i]:?}" || failed=1
    done
    for ((i=${#SAVED_FILES[@]}-1; i>=0; i--)); do
        if [ -e "$RESTORE_PATH/${SAVED_FILES[i]}" ] || [ -L "$RESTORE_PATH/${SAVED_FILES[i]}" ]; then
            failed=1
        else
            mv -- "$RESTORE_JOURNAL/${SAVED_FILES[i]}" "$RESTORE_PATH/${SAVED_FILES[i]}" || failed=1
        fi
    done
    return "$failed"
}

stop_panel_services() {
    local services
    if services=$(docker compose config --services 2>/dev/null); then
        services=$(printf '%s\n' "$services" | grep -vx remnawave-db)
        if [ -n "$services" ]; then
            # shellcheck disable=SC2086
            docker compose stop $services || return 1
        fi
    else
        docker compose stop || return 1
    fi
}

rollback_database() {
    if [ "$APP_START_ATTEMPTED" = true ]; then
        # Compose may have started some services before returning failure.
        stop_panel_services && docker compose up -d remnawave-db || return 1
    fi
    echo -e "${BLUE}Putting the previous database back from $SAFETY_DUMP...${NC}"
    docker exec -e PGPASSWORD remnawave-db psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
        -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;" >/dev/null &&
        docker exec -i -e PGPASSWORD remnawave-db psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
            --set ON_ERROR_STOP=on < "$SAFETY_DUMP" >/dev/null
}

restore_cleanup() {
    local rc=$? safe_to_restart=true
    if [ "$rc" -ne 0 ]; then
        if [ "$DB_CHANGED" = true ]; then
            if (cd "$RESTORE_PATH" && rollback_database); then
                echo -e "${YELLOW}⚠ Previous database restored${NC}"
            else
                echo -e "${RED}✖ Database rollback failed; import $SAFETY_DUMP manually${NC}"
                safe_to_restart=false
            fi
        fi
        if [ "$mode" = 1 ]; then
            if [ "$NEW_PROJECT_STARTED" = true ]; then
                (cd "$RESTORE_PATH" && docker compose down) || safe_to_restart=false
            fi
            if ! revert_restore_files; then
                echo -e "${RED}✖ Could not revert all files; previous copies are in $RESTORE_JOURNAL${NC}"
                return "$rc"
            fi
        fi
        if [ "$safe_to_restart" = true ] && [ "$SERVICES_STOPPED" = true ]; then
            echo -e "${BLUE}Starting the services that were stopped for the restore...${NC}"
            (cd "$RESTORE_PATH" && docker compose up -d) ||
                echo -e "${YELLOW}⚠ Could not start them: cd $RESTORE_PATH && docker compose up -d${NC}"
        elif [ "$safe_to_restart" = false ]; then
            echo -e "${YELLOW}⚠ Panel services left stopped; check the rollback errors above${NC}"
        fi
    fi
    rm -rf -- "$RESTORE_WORK"
    return "$rc"
}
trap restore_cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$RESTORE_STAGE" || exit 1
if [ "$mode" = "1" ]; then
    tar -xzf "$BACKUP_ARCHIVE" -C "$RESTORE_STAGE" || exit 1
else
    tar -xzf "$BACKUP_ARCHIVE" -C "$RESTORE_STAGE" "$DB_MEMBER" || exit 1
fi

if [[ "$DB_MEMBER" = *.gz ]]; then
    gunzip -c "$RESTORE_STAGE/$DB_MEMBER" > "$RESTORE_WORK/database.sql" || exit 1
    rm -f -- "$RESTORE_STAGE/$DB_MEMBER" || exit 1
else
    mv -- "$RESTORE_STAGE/$DB_MEMBER" "$RESTORE_WORK/database.sql" || exit 1
fi
if [ ! -s "$RESTORE_WORK/database.sql" ]; then
    echo -e "${RED}✖ The database dump is empty${NC}"
    exit 1
fi
rm -f -- "$RESTORE_STAGE/db_backup.sql" "$RESTORE_STAGE/db_backup.sql.gz" || exit 1

cd "$RESTORE_PATH" || exit 1
if [ "$mode" = "1" ]; then
    if [ -f docker-compose.yml ]; then
        running=$(docker compose ps -q) || exit 1
        if [ -n "$running" ]; then
            SERVICES_STOPPED=true
            docker compose stop || exit 1
        fi
    fi
    apply_restore_files "$RESTORE_STAGE" || exit 1
    if ! docker compose config --quiet; then
        echo -e "${RED}✖ Error: Restored Compose configuration is invalid${NC}"
        exit 1
    fi
fi

if [ -f "$RESTORE_PATH/docker-compose.yml" ]; then
    if [ -f "$RESTORE_PATH/.env" ]; then
        echo -e "${GREEN}✔ Found .env file, loading database credentials...${NC}"
        POSTGRES_USER=$(env_file_value "$RESTORE_PATH/.env" POSTGRES_USER "${POSTGRES_USER:-}")
        POSTGRES_PASSWORD=$(env_file_value "$RESTORE_PATH/.env" POSTGRES_PASSWORD "${POSTGRES_PASSWORD:-}")
        POSTGRES_DB=$(env_file_value "$RESTORE_PATH/.env" POSTGRES_DB "${POSTGRES_DB:-}")
    else
        echo -e "${YELLOW}⚠ No .env file found in $RESTORE_PATH${NC}"
    fi

    if [ -z "$POSTGRES_USER" ] || [ -z "$POSTGRES_DB" ] || [ -z "$POSTGRES_PASSWORD" ]; then
        echo -e "${YELLOW}⚠ Database credentials not fully found in .env or environment. Please provide them.${NC}"
        prompt_input "${BLUE}Enter PostgreSQL username${NC}" POSTGRES_USER "${POSTGRES_USER:-postgres}"
        prompt_input "${BLUE}Enter PostgreSQL database name${NC}" POSTGRES_DB "${POSTGRES_DB:-remnawave}"
        prompt_input "${BLUE}Enter PostgreSQL password${NC}" POSTGRES_PASSWORD ""
    fi
    export PGPASSWORD="$POSTGRES_PASSWORD"

    if [ "$mode" = "2" ]; then
        running=$(docker compose ps -q) || exit 1
        if [ -n "$running" ]; then
            SERVICES_STOPPED=true
            stop_panel_services || exit 1
        fi
    fi

    echo -e "${BLUE}Starting database container...${NC}"
    NEW_PROJECT_STARTED=true
    docker compose up -d remnawave-db
    if [ $? -ne 0 ]; then
        echo -e "${RED}✖ Error: Failed to start remnawave-db${NC}"
        exit 1
    fi

    echo -e "${BLUE}Waiting for database container to be ready...${NC}"
    db_ready=false
    for _ in $(seq 1 60); do
        if docker exec remnawave-db pg_isready -t 1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1; then
            db_ready=true
            break
        fi
        sleep 1
    done
    if [ "$db_ready" = false ]; then
        echo -e "${RED}✖ Error: PostgreSQL did not become ready; restore aborted before importing the dump${NC}"
        exit 1
    fi

    # Save the current database before changing its schema.
    SAFETY_DIR=$(mktemp -d "${RESTORE_PATH%/}_pre_restore_$(date +%Y%m%d_%H%M%S).XXXXXX") || exit 1
    SAFETY_DUMP="$SAFETY_DIR/database.sql"
    echo -e "${BLUE}Saving current database to $SAFETY_DUMP...${NC}"
    if ! docker exec -e PGPASSWORD remnawave-db pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" > "$SAFETY_DUMP" ||
       [ ! -s "$SAFETY_DUMP" ]; then
        rm -f -- "$SAFETY_DUMP"
        rmdir -- "$SAFETY_DIR"
        echo -e "${RED}✖ Could not dump the current database${NC}"
        exit 1
    fi

    echo -e "${BLUE}Dropping existing schema in database '$POSTGRES_DB'...${NC}"
    if ! docker exec -e PGPASSWORD remnawave-db psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
            -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;"; then
        echo -e "${RED}✖ Error: Failed to drop schema${NC}"
        exit 1
    fi
    DB_CHANGED=true

    echo -e "${BLUE}Restoring database dump...${NC}"
    if ! docker exec -i -e PGPASSWORD remnawave-db psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
            --set ON_ERROR_STOP=on < "$RESTORE_WORK/database.sql"; then
        echo -e "${RED}✖ Error: Failed to restore database${NC}"
        docker compose logs remnawave-db
        exit 1
    fi

    APP_START_ATTEMPTED=true
    echo -e "${BLUE}Starting all containers (migrations will be applied automatically if needed)...${NC}"
    docker compose up -d
    if [ $? -ne 0 ]; then
        echo -e "${RED}✖ Error: Failed to start containers${NC}"
        exit 1
    fi
else
    echo -e "${RED}✖ Error: docker-compose.yml not found. Required for database restore.${NC}"
    exit 1
fi

echo -e "${GREEN}====================================================${NC}"
echo -e "${GREEN}   Backup restored successfully at: $RESTORE_PATH${NC}"
echo -e "${GREEN}   Containers are running.${NC}"
echo -e "${GREEN}====================================================${NC}"
echo -e "${BLUE}Check container status with: ${YELLOW}docker compose ps${NC}"
