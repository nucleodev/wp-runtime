# Remove all legacy runtime images

set -euo pipefail

echo "Isso removerá todas as imagens do Legacy Runtime."
read -r -p "Continuar? [y/N] " confirm
if [[ "${confirm,,}" != "y" ]]; then
    echo "Cancelado"
    exit 0
fi
echo

args=()
if [[ "${usage_force:-}" == "yes" ]]; then
    args+=("-f")
fi

mapfile -t LEGACY_RUNTIME_IMAGES < <(docker images -f "reference=example-org/wordpress-image" -f "reference=*/example-org/wordpress-image" -q)
TOTAL_IMAGES=${#LEGACY_RUNTIME_IMAGES[@]}

if ((TOTAL_IMAGES > 0)); then
    echo "Removendo ${TOTAL_IMAGES} imagem(ns)..."
    docker image rm "${args[@]}" "${LEGACY_RUNTIME_IMAGES[@]}" 2>/dev/null
    echo "Imagens do Legacy Runtime removidas com sucesso."
else
    echo "Nenhuma imagem do Legacy Runtime encontrada."
    exit 0
fi
