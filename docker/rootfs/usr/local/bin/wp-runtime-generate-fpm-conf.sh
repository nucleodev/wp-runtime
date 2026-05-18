#!/usr/bin/env sh

set -eu

# Defaults
: "${PHP_FPM_POOL_NAME:=www}"
: "${PHP_FPM_USER:=www-data}"
: "${PHP_FPM_GROUP:=www-data}"
: "${PHP_FPM_LISTEN:=0.0.0.0:9000}"
: "${PHP_FPM_LISTEN_MODE:=0660}"
: "${PHP_FPM_MAX_REQUESTS:=1000}"
: "${PHP_FPM_POOL_CONF:=/usr/local/etc/php-fpm.d/www.conf}"

# Estimated memory per worker (Laravel tends to use 60–100MB)
: "${AVG_MEM_PER_CHILD_MB:=64}"
# Memory reserved for the OS, opcache, NGINX, etc.
: "${MEM_OVERHEAD_MB:=64}"
# Number of workers per vCPU in the CPU cap
: "${WORKERS_PER_CPU:=16}"

# PHP values
: "${PHP_MEMORY_LIMIT:=128M}"
: "${PHP_UPLOAD_MAX_FILESIZE:=64M}"
: "${PHP_POST_MAX_SIZE:=96M}"
: "${PHP_MAX_INPUT_VARS:=2000}"
: "${PHP_MAX_INPUT_TIME:=60}"
# Execution limit controlled internally by the script
: "${PHP_MAX_EXECUTION_TIME:=90}"
# FPM execution limit (must be at least "PHP_MAX_EXECUTION_TIME")
: "${PHP_REQUEST_TERMINATE_TIMEOUT:=95}"

to_mb() {
    awk -v b="$1" 'BEGIN{printf "%d", int(b/1024/1024)}'
}

detect_mem_limit_mb() {
    # cgroup v2
    if [ -f /sys/fs/cgroup/memory.max ]; then
        mem_max=$(cat /sys/fs/cgroup/memory.max)
        if [ "$mem_max" = "max" ]; then
            # No explicit limit -> use MemTotal as an approximation
            kb=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
            echo $((kb / 1024))
        else
            to_mb "$mem_max"
        fi
    # cgroup v1
    elif [ -f /sys/fs/cgroup/memory/memory.limit_in_bytes ]; then
        lim=$(cat /sys/fs/cgroup/memory/memory.limit_in_bytes)
        # Some runtimes set an extremely large "infinite limit": fall back to MemTotal
        if [ "$lim" -ge 9223372036850000000 ]; then
            kb=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
            echo $((kb / 1024))
        else
            to_mb "$lim"
        fi
    else
        # Fallback
        kb=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
        echo $((kb / 1024))
    fi
}

detect_cpus() {
    # cgroup v2
    if [ -f /sys/fs/cgroup/cpu.max ]; then
        # Declare the quota and period variables
        read -r quota period </sys/fs/cgroup/cpu.max
        if [ "$quota" = "max" ]; then
            nproc
        else
            awk -v q="$quota" -v p="$period" 'BEGIN{ if (p<=0) print 0; else printf "%.4f", q/p }'
        fi
    # cgroup v1
    elif [ -f /sys/fs/cgroup/cpu/cpu.cfs_quota_us ]; then
        quota=$(cat /sys/fs/cgroup/cpu/cpu.cfs_quota_us)
        period=$(cat /sys/fs/cgroup/cpu/cpu.cfs_period_us)
        if [ "${quota:-1}" -lt 0 ]; then
            nproc
        else
            awk -v q="$quota" -v p="$period" 'BEGIN{ if (p<=0) print 0; else printf "%.4f", q/p }'
        fi
    else
        nproc
    fi
}

# Calculations
MEM_LIMIT_MB=$(detect_mem_limit_mb)
CPUS_FLOAT=$(detect_cpus)

# Teto por CPU
CPU_MAX_CHILDREN=$(
    awk -v c="$CPUS_FLOAT" -v w="$WORKERS_PER_CPU" 'BEGIN{
        v=c*w;
        if (v<1) v=1;
        printf "%d", (v==int(v)? v : int(v)+1);
    }'
)

# Memory cap
USABLE_MB=$((MEM_LIMIT_MB - MEM_OVERHEAD_MB))
if [ "$USABLE_MB" -lt 64 ]; then
    USABLE_MB=64
fi

MEM_MAX_CHILDREN=$((USABLE_MB / AVG_MEM_PER_CHILD_MB))
if [ "$MEM_MAX_CHILDREN" -lt 1 ]; then
    MEM_MAX_CHILDREN=1
fi

# Choose the lower of the two caps
PM_MAX_CHILDREN=$MEM_MAX_CHILDREN
if [ "$CPU_MAX_CHILDREN" -gt 0 ] && [ "$CPU_MAX_CHILDREN" -lt "$PM_MAX_CHILDREN" ]; then
    PM_MAX_CHILDREN=$CPU_MAX_CHILDREN
fi

if [ "$PM_MAX_CHILDREN" -lt 1 ]; then PM_MAX_CHILDREN=1; fi

# Parâmetros "dynamic" proporcionais
pm_start=$(((PM_MAX_CHILDREN + 3) / 4))     # ~25%
pm_min_spare=$(((PM_MAX_CHILDREN + 4) / 5)) # ~20%
pm_max_spare=$(((PM_MAX_CHILDREN + 1) / 2)) # ~50%

# floor = 1
[ "$pm_start" -lt 1 ] && pm_start=1
[ "$pm_min_spare" -lt 1 ] && pm_min_spare=1
[ "$pm_max_spare" -lt 1 ] && pm_max_spare=1

# cap = PM_MAX_CHILDREN
[ "$pm_start" -gt "$PM_MAX_CHILDREN" ] && pm_start="$PM_MAX_CHILDREN"
[ "$pm_min_spare" -gt "$PM_MAX_CHILDREN" ] && pm_min_spare="$PM_MAX_CHILDREN"
[ "$pm_max_spare" -gt "$PM_MAX_CHILDREN" ] && pm_max_spare="$PM_MAX_CHILDREN"

# ordering
[ "$pm_min_spare" -gt "$pm_max_spare" ] && pm_min_spare="$pm_max_spare"
[ "$pm_start" -gt "$pm_max_spare" ] && pm_start="$pm_max_spare"

# Emite o pool
mkdir -p "$(dirname "$PHP_FPM_POOL_CONF")"
cat >"$PHP_FPM_POOL_CONF" <<EOF
[${PHP_FPM_POOL_NAME}]
listen = ${PHP_FPM_LISTEN}
user = ${PHP_FPM_USER}
group = ${PHP_FPM_GROUP}
listen.owner = ${PHP_FPM_USER}
listen.group = ${PHP_FPM_GROUP}
listen.mode = ${PHP_FPM_LISTEN_MODE}

pm = dynamic
pm.max_children = ${PM_MAX_CHILDREN}
pm.start_servers = ${pm_start}
pm.min_spare_servers = ${pm_min_spare}
pm.max_spare_servers = ${pm_max_spare}
pm.max_requests = ${PHP_FPM_MAX_REQUESTS}

php_flag[display_errors] = off
php_admin_value[memory_limit] = ${PHP_MEMORY_LIMIT}
php_admin_value[upload_max_filesize] = ${PHP_UPLOAD_MAX_FILESIZE}
php_admin_value[post_max_size] = ${PHP_POST_MAX_SIZE}
php_admin_value[max_input_time] = ${PHP_MAX_INPUT_TIME}
php_admin_value[max_input_vars] = ${PHP_MAX_INPUT_VARS}
php_admin_value[max_execution_time] = ${PHP_MAX_EXECUTION_TIME}
request_terminate_timeout = ${PHP_REQUEST_TERMINATE_TIMEOUT}

env[TMP] = /tmp
env[TMPDIR] = /tmp
env[TEMP] = /tmp

; Allow Laravel to access container environment variables (required to set them via Docker)
clear_env = no

; Send worker stdout/stderr to the FPM error_log
catch_workers_output = yes
decorate_workers_output = no
EOF

echo "PHP FPM Conf: MEM=${MEM_LIMIT_MB}MB (usável ~${USABLE_MB}MB), CPUS≈${CPUS_FLOAT}, max_children=${PM_MAX_CHILDREN}"
