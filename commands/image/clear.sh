#!/usr/bin/env bash
set -Eeuo pipefail

# Remove all WP Runtime images

echo "Isso removerá todas as imagens do WP Runtime."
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

mapfile -t WPR_IMAGES < <(docker images -f "reference=nucleodev/wp-runtime" -f "reference=*/nucleodev/wp-runtime" -q)
TOTAL_IMAGES=${#WPR_IMAGES[@]}

if ((TOTAL_IMAGES > 0)); then
    echo "Removendo ${TOTAL_IMAGES} imagem(ns)..."
    docker image rm "${args[@]}" "${WPR_IMAGES[@]}" 2>/dev/null
    echo "Imagens do WP Runtime removidas com sucesso."
else
    echo "Nenhuma imagem do WP Runtime encontrada."
    exit 0
fi
