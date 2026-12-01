#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/kube.sh"

CATALOG_PORT=${SEED_CATALOG_PORT:-18091}
BASE_URL="http://127.0.0.1:${CATALOG_PORT}"
ACCOUNTS_DB=${SEED_ACCOUNTS_DB:-accounts}
POSTGRES_POD=${SEED_POSTGRES_POD:-postgresql-0}
SEED_PREFIX=${SEED_PREFIX:-Demo}
SEED_RUN_ID=${SEED_RUN_ID:-$(date +%Y%m%d%H%M%S)}

TMP_DIR=""
FORWARD_PID=""
PRODUCTS_CREATED=0
PRODUCTS_FAILED=0

PALETTE=(
  "#2563eb" "#7c3aed" "#db2777" "#ea580c" "#16a34a" "#0d9488"
  "#4f46e5" "#b45309" "#dc2626" "#0891b2" "#65a30d" "#c026d3"
)

PRODUCT_BASES=(
  "Remera básica de algodón"
  "Buzo oversize con capucha"
  "Zapatillas urbanas livianas"
  "Botas de cuero casual"
  "Mochila impermeable urbana"
  "Billetera compacta de cuero"
  "Auriculares inalámbricos"
  "Teclado mecánico compacto"
  "Lámpara de escritorio"
  "Taza de cerámica"
  "Novela contemporánea"
  "Cuaderno de tapa dura"
  "Crema facial hidratante"
  "Perfume cítrico"
  "Botella deportiva"
  "Pelota de entrenamiento"
  "Rompecabezas de madera"
  "Peluche suave"
  "Café de especialidad"
  "Chocolate artesanal"
  "Reloj minimalista"
  "Collar de acero"
  "Maceta con planta"
  "Set de marcadores"
)

PRODUCT_CATEGORIES=(
  apparel
  apparel
  footwear
  footwear
  bags
  bags
  tech
  tech
  home
  home
  books
  books
  beauty
  beauty
  sports
  sports
  toys
  toys
  food
  food
  jewelry
  jewelry
  plants
  stationery
)

usage() {
  printf 'Usage: %s <count>\n' "$(basename "$0")" >&2
  printf 'Example: make seed-products COUNT=200\n' >&2
}

cleanup() {
  if [ -n "${FORWARD_PID:-}" ]; then
    kill "$FORWARD_PID" 2>/dev/null || true
    wait "$FORWARD_PID" 2>/dev/null || true
  fi
  if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "${TMP_DIR:?}"
  fi
}

set_price_range() {
  local category="$1"
  case "$category" in
    apparel)
      ARS_MIN=8999; ARS_MAX=59999; USD_MIN_CENTS=1999; USD_MAX_CENTS=7999 ;;
    footwear)
      ARS_MIN=29999; ARS_MAX=149999; USD_MIN_CENTS=3999; USD_MAX_CENTS=14999 ;;
    bags)
      ARS_MIN=14999; ARS_MAX=89999; USD_MIN_CENTS=2999; USD_MAX_CENTS=9999 ;;
    tech)
      ARS_MIN=19999; ARS_MAX=199999; USD_MIN_CENTS=2999; USD_MAX_CENTS=19999 ;;
    home)
      ARS_MIN=6999; ARS_MAX=79999; USD_MIN_CENTS=1499; USD_MAX_CENTS=8999 ;;
    books)
      ARS_MIN=3999; ARS_MAX=29999; USD_MIN_CENTS=999; USD_MAX_CENTS=3999 ;;
    beauty)
      ARS_MIN=5999; ARS_MAX=49999; USD_MIN_CENTS=1299; USD_MAX_CENTS=5999 ;;
    sports)
      ARS_MIN=7999; ARS_MAX=69999; USD_MIN_CENTS=1599; USD_MAX_CENTS=7999 ;;
    toys)
      ARS_MIN=5999; ARS_MAX=49999; USD_MIN_CENTS=1299; USD_MAX_CENTS=5999 ;;
    food)
      ARS_MIN=2999; ARS_MAX=19999; USD_MIN_CENTS=699; USD_MAX_CENTS=2999 ;;
    jewelry)
      ARS_MIN=9999; ARS_MAX=99999; USD_MIN_CENTS=1999; USD_MAX_CENTS=11999 ;;
    plants)
      ARS_MIN=4999; ARS_MAX=39999; USD_MIN_CENTS=999; USD_MAX_CENTS=4999 ;;
    stationery)
      ARS_MIN=2999; ARS_MAX=24999; USD_MIN_CENTS=799; USD_MAX_CENTS=2999 ;;
    *)
      ARS_MIN=4999; ARS_MAX=49999; USD_MIN_CENTS=999; USD_MAX_CENTS=4999 ;;
  esac
}

write_svg() {
  local category="$1"
  local color="$2"
  local file="$3"
  local icon
  case "$category" in
    apparel)
      icon='<path d="M112 96l32-24h32l32 24 32-10 16 40-40 14v92H104v-92l-40-14 16-40z" fill="#fff"/><path d="M136 72c8 16 40 16 48 0" stroke="#0f172a" stroke-width="8" fill="none" opacity=".25"/>'
      ;;
    footwear)
      icon='<path d="M72 214c0-18 18-34 38-38l22-44 58 16-18 42 78 8c22 2 38 14 38 28v14H72z" fill="#fff"/><path d="M72 226h234v18H72z" fill="#0f172a" opacity=".3"/>'
      ;;
    bags)
      icon='<rect x="102" y="104" width="116" height="132" rx="26" fill="#fff"/><path d="M132 104c0-28 56-28 56 0" stroke="#fff" stroke-width="16" fill="none"/><rect x="126" y="160" width="68" height="36" rx="10" fill="#0f172a" opacity=".2"/>'
      ;;
    tech)
      icon='<path d="M96 180v-20c0-44 36-80 64-80s64 36 64 80v20" stroke="#fff" stroke-width="18" fill="none"/><rect x="78" y="172" width="38" height="70" rx="16" fill="#fff"/><rect x="204" y="172" width="38" height="70" rx="16" fill="#fff"/>'
      ;;
    home)
      icon='<path d="M104 150h112l-24-70h-64z" fill="#fff"/><rect x="150" y="150" width="20" height="80" fill="#fff"/><rect x="118" y="230" width="84" height="14" rx="7" fill="#fff"/>'
      ;;
    books)
      icon='<rect x="92" y="92" width="136" height="150" rx="12" fill="#fff"/><rect x="112" y="112" width="96" height="14" rx="7" fill="#0f172a" opacity=".25"/><rect x="112" y="142" width="96" height="14" rx="7" fill="#0f172a" opacity=".25"/><rect x="112" y="172" width="64" height="14" rx="7" fill="#0f172a" opacity=".25"/>'
      ;;
    beauty)
      icon='<rect x="132" y="120" width="56" height="116" rx="18" fill="#fff"/><rect x="148" y="88" width="24" height="36" rx="8" fill="#fff"/><rect x="132" y="164" width="56" height="30" fill="#0f172a" opacity=".2"/>'
      ;;
    sports)
      icon='<circle cx="160" cy="160" r="78" fill="#fff"/><path d="M160 82c-24 42-24 114 0 156M82 160c42-24 114-24 156 0" stroke="#0f172a" stroke-width="8" opacity=".25" fill="none"/>'
      ;;
    toys)
      icon='<rect x="92" y="92" width="64" height="64" rx="10" fill="#fff"/><rect x="164" y="92" width="64" height="64" rx="10" fill="#fff" opacity=".75"/><rect x="92" y="164" width="64" height="64" rx="10" fill="#fff" opacity=".75"/><rect x="164" y="164" width="64" height="64" rx="10" fill="#fff"/>'
      ;;
    food)
      icon='<path d="M98 128h112v56c0 34-28 62-56 62s-56-28-56-62z" fill="#fff"/><path d="M210 142h18c18 0 30 14 30 30s-12 30-30 30h-18" stroke="#fff" stroke-width="14" fill="none"/><path d="M130 104c-8-14 8-22 0-36M162 104c-8-14 8-22 0-36M194 104c-8-14 8-22 0-36" stroke="#fff" stroke-width="8" fill="none" opacity=".7"/>'
      ;;
    jewelry)
      icon='<rect x="146" y="72" width="28" height="60" rx="10" fill="#fff"/><rect x="146" y="188" width="28" height="60" rx="10" fill="#fff"/><circle cx="160" cy="160" r="54" fill="#fff"/><circle cx="160" cy="160" r="32" fill="none" stroke="#0f172a" stroke-width="6" opacity=".25"/><path d="M160 142v20l14 10" stroke="#0f172a" stroke-width="6" opacity=".4"/>'
      ;;
    plants)
      icon='<path d="M100 174h120l-14 86h-92z" fill="#fff"/><path d="M160 174c0-38-32-54-54-58 0 32 20 54 54 58zM160 174c0-48 34-70 62-74 0 40-26 66-62 74z" fill="#fff" opacity=".8"/>'
      ;;
    stationery)
      icon='<rect x="92" y="96" width="136" height="128" rx="12" fill="#fff"/><rect x="112" y="120" width="96" height="12" rx="6" fill="#0f172a" opacity=".25"/><rect x="112" y="146" width="96" height="12" rx="6" fill="#0f172a" opacity=".25"/><path d="M214 96l28 28-84 84-38 10 10-38z" fill="#fff" opacity=".9"/>'
      ;;
    *)
      icon='<circle cx="160" cy="160" r="72" fill="#fff"/>'
      ;;
  esac
  cat >"$file" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 320" role="img"><rect width="320" height="320" rx="32" fill="${color}"/>${icon}</svg>
EOF
}

create_product() {
  local owner="$1"
  local index="$2"
  local slot=$(( (index - 1) % ${#PRODUCT_BASES[@]} ))
  local base="${PRODUCT_BASES[$slot]}"
  local category="${PRODUCT_CATEGORIES[$slot]}"
  local palette_index=$(( index % ${#PALETTE[@]} ))
  local color="${PALETTE[$palette_index]}"
  local image="$TMP_DIR/product-${index}.svg"
  local sequence
  local label
  local name
  local description
  local stock
  local currency
  local price
  local response
  local product_id

  printf -v sequence '%03d' "$index"
  label="${SEED_PREFIX} ${SEED_RUN_ID}"
  label=${label# }
  label=${label% }
  if [ -n "$label" ]; then
    name="${base} · ${label} ${sequence}"
  else
    name="${base} · ${sequence}"
  fi
  description="${base}. Producto de demostración generado para pruebas del catálogo."
  stock=$(( (index * 37) % 196 + 5 ))

  set_price_range "$category"
  if [ $(( index % 5 )) -eq 0 ]; then
    currency=USD
    local cents=$(( USD_MIN_CENTS + (index * 104729) % (USD_MAX_CENTS - USD_MIN_CENTS + 1) ))
    price=$(printf '%d.%02d' $(( cents / 100 )) $(( cents % 100 )))
  else
    currency=ARS
    price=$(( ARS_MIN + (index * 7919) % (ARS_MAX - ARS_MIN + 1) ))
  fi

  write_svg "$category" "$color" "$image"

  if ! response=$(curl -fsS -X POST "${BASE_URL}/catalog/products?ownerAccountId=${owner}" \
      --form-string "name=${name}" \
      --form-string "description=${description}" \
      --form-string "price=${price}" \
      --form-string "currency=${currency}" \
      --form-string "stock=${stock}" \
      -F "images=@${image};type=image/svg+xml"); then
    log_error "Could not create product ${index} for account ${owner}."
    return 1
  fi

  if ! product_id=$(printf '%s' "$response" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' 2>/dev/null); then
    product_id=""
  fi
  if [ -z "$product_id" ]; then
    log_error "catalog-api returned an unexpected response for product ${index}."
    return 1
  fi

  if ! curl -fsS -X POST "${BASE_URL}/catalog/publication/publish/${product_id}?ownerAccountId=${owner}" >/dev/null; then
    log_error "Product ${index} was created as draft but could not be published."
    return 1
  fi

  PRODUCTS_CREATED=$(( PRODUCTS_CREATED + 1 ))
  if [ $(( PRODUCTS_CREATED % 25 )) -eq 0 ]; then
    log_info "Published ${PRODUCTS_CREATED}/${COUNT} products."
  fi
}

main() {
  if [ "$#" -ne 1 ]; then
    usage
    exit 1
  fi

  COUNT="$1"
  case "$COUNT" in
    ''|*[!0-9]*)
      log_error "COUNT must be a positive integer."
      exit 1
      ;;
  esac
  if [ "$COUNT" -le 0 ]; then
    log_error "COUNT must be greater than zero."
    exit 1
  fi

  require_cmd kubectl
  require_cmd curl
  require_cmd python3

  TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/fes-seed.XXXXXX")
  trap cleanup EXIT

  local accounts_raw
  if ! accounts_raw=$(k -n platform exec "$POSTGRES_POD" -- psql -v ON_ERROR_STOP=1 -U postgres -d "$ACCOUNTS_DB" -tAc "SELECT id FROM accounts ORDER BY created_at, id"); then
    log_error "Could not read accounts from PostgreSQL (${ACCOUNTS_DB})."
    exit 1
  fi

  local -a ACCOUNTS=()
  local account_id
  while IFS= read -r account_id; do
    account_id=${account_id//[[:space:]]/}
    if [ -n "$account_id" ]; then
      ACCOUNTS+=("$account_id")
    fi
  done <<< "$accounts_raw"

  local account_count=${#ACCOUNTS[@]}
  if [ "$account_count" -eq 0 ]; then
    log_error "No accounts found in ${ACCOUNTS_DB}; log in to the app first."
    exit 1
  fi
  if [ "$COUNT" -lt "$account_count" ]; then
    log_error "COUNT (${COUNT}) must be at least the number of accounts (${account_count}) so every account gets products."
    exit 1
  fi

  local accounts_without_shop
  accounts_without_shop=$(k -n platform exec "$POSTGRES_POD" -- psql -v ON_ERROR_STOP=1 -U postgres -d "$ACCOUNTS_DB" -tAc "SELECT count(*) FROM accounts a LEFT JOIN shops s ON s.account_id = a.id WHERE s.id IS NULL" 2>/dev/null || true)
  accounts_without_shop=${accounts_without_shop//[[:space:]]/}
  if [ -n "$accounts_without_shop" ] && [ "$accounts_without_shop" -gt 0 ]; then
    log_warn "${accounts_without_shop} account(s) have no shop; their products will be published, but seller details may be incomplete."
  fi

  log_info "Found ${account_count} account(s); seeding ${COUNT} products."

  k -n apps port-forward service/catalog-api "${CATALOG_PORT}:8080" >"$TMP_DIR/catalog-port-forward.log" 2>&1 &
  FORWARD_PID=$!

  local catalog_ready=0
  for _ in {1..30}; do
    if curl -fsS "${BASE_URL}/actuator/health/readiness" >/dev/null 2>&1; then
      catalog_ready=1
      break
    fi
    if ! kill -0 "$FORWARD_PID" 2>/dev/null; then
      break
    fi
    sleep 1
  done
  if [ "$catalog_ready" -ne 1 ]; then
    log_error "catalog-api is not reachable at ${BASE_URL}."
    sed -n '1,20p' "$TMP_DIR/catalog-port-forward.log" >&2 || true
    exit 1
  fi

  local product_index=0
  while [ "$product_index" -lt "$COUNT" ]; do
    for account in "${ACCOUNTS[@]}"; do
      product_index=$(( product_index + 1 ))
      if [ "$product_index" -gt "$COUNT" ]; then
        break
      fi
      if ! create_product "$account" "$product_index"; then
        PRODUCTS_FAILED=$(( PRODUCTS_FAILED + 1 ))
      fi
    done
  done

  log_info "Created and published ${PRODUCTS_CREATED} of ${COUNT} products for ${account_count} account(s)."
  if [ "$PRODUCTS_FAILED" -gt 0 ]; then
    log_error "${PRODUCTS_FAILED} product(s) failed."
    exit 1
  fi
}

main "$@"
