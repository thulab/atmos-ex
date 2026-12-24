#!/usr/bin/env bash
# 场景名称：os jdk
# 测试目的：验证不同操作系统和 JDK 环境下的运行兼容性。
# 具体步骤：
# 步骤一：准备测试所需的 IoTDB 环境、配置和数据。
# 步骤二：部署并启动目标 IoTDB 服务及相关测试工具。
# 步骤三：调用当前场景实现执行指定测试负载。
# 步骤四：监控测试过程并收集运行状态和结果数据。
# 步骤五：保存测试结果、更新任务状态并清理测试现场。
if [ -z "${BASH_VERSION:-}" ]; then
    exec bash "$0" "$@"
fi
if shopt -oq posix; then
    exec bash "${BASH_SOURCE[0]}" "$@"
fi

set -u
set -o pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=script/common/runtime_common.sh
source "${SCRIPT_DIR}/../common/runtime_common.sh"
# shellcheck source=script/common/benchmark_common.sh
source "${SCRIPT_DIR}/../common/benchmark_common.sh"
# shellcheck source=script/common/protocol_common.sh
source "${SCRIPT_DIR}/../common/protocol_common.sh"
# shellcheck source=script/common/monitor_common.sh
source "${SCRIPT_DIR}/../common/monitor_common.sh"
# shellcheck source=script/common/remote_common.sh
source "${SCRIPT_DIR}/../common/remote_common.sh"

readonly ACCOUNT="${ACCOUNT:-root}"
readonly REMOTE_ACCOUNT="${REMOTE_ACCOUNT:-Administrator}"
readonly IoTDB_PW="${IoTDB_PW:-TimechoDB@2021}"
readonly test_type="${test_type:-os_jdk}"
readonly TEST_TYPE="${TEST_TYPE:-${test_type}}"

readonly INIT_PATH="${INIT_PATH:-/data/atmos/zk_test}"
readonly ATMOS_PATH="${ATMOS_PATH:-${INIT_PATH}/atmos-ex}"
readonly BM_PATH="${BM_PATH:-${INIT_PATH}/iot-benchmark}"
readonly JDK_PATH="${JDK_PATH:-${INIT_PATH}/jdk}"
readonly BUCKUP_PATH="${BUCKUP_PATH:-/nasdata/repository/os_jdk}"
readonly REPOS_PATH="${REPOS_PATH:-/nasdata/repository/master}"
readonly BM_REPOS_PATH="${BM_REPOS_PATH:-/nasdata/repository/iot-benchmark}"

readonly TEST_INIT_PATH="${TEST_INIT_PATH:-/data/atmos/first-rest-test}"
readonly TEST_IOTDB_PATH="${TEST_IOTDB_PATH:-${TEST_INIT_PATH}/apache-iotdb}"
readonly TEST_BM_PATH="${TEST_BM_PATH:-${TEST_INIT_PATH}/iot-benchmark}"
readonly LOCAL_BM_RESULT_DIR="${TEST_BM_PATH}/TestResult/csvOutput"
readonly TEST_INIT_PATH_W="D:\\first-rest-test"
readonly TEST_IOTDB_PATH_W="D:\\first-rest-test\\apache-iotdb"
readonly TEST_IOTBM_PATH_W_RP="D:\\first-rest-test\\iot-benchmark\\data\\csvOutput\\*result.csv"
readonly JDK_PATH_W="D:\\jdk"

readonly -a protocol_class=(
    0
    org.apache.iotdb.consensus.simple.SimpleConsensus
    org.apache.iotdb.consensus.ratis.RatisConsensus
    org.apache.iotdb.consensus.iot.IoTConsensus
    org.apache.iotdb.consensus.iot.IoTConsensusV2
)
readonly -a protocol_list=(223)
readonly -a jdk_list=(OpenJDK17 OpenJDK21 TencentKona17 TencentKona21 DragonWell17 DragonWell21)
readonly -a ts_list=(aligned tablemode)
readonly -a os_list_all=(0 ubuntu22 ubuntu24 centos7 centos8 WIN16 WIN22)
readonly -a IP_list_all=(0 172.20.70.37 172.20.70.28 172.20.70.39 172.20.70.41 172.20.70.43 172.20.70.50)
os_list=(0)
IP_list=(0)

readonly MYSQLHOSTNAME="${MYSQLHOSTNAME:-111.200.37.158}"
readonly PORT="${PORT:-13306}"
readonly USERNAME="${USERNAME:-iotdbatm}"
readonly MYSQL_PASSWORD="${ATMOS_DB_PASSWORD:-}"
readonly DBNAME="${DBNAME:-QA_ATM}"
readonly TABLENAME="${TABLENAME:-ex_os_jdk_T}"
readonly TASK_TABLENAME="${TASK_TABLENAME:-commit_history}"
readonly METRIC_SERVER="${METRIC_SERVER:-${metric_server:-111.200.37.158:19090}}"
readonly MONITOR_TIMEOUT_SECONDS="${MONITOR_TIMEOUT_SECONDS:-3600}"
readonly MONITOR_POLL_INTERVAL_SECONDS="${MONITOR_POLL_INTERVAL_SECONDS:-5}"
readonly DEFAULT_DISK_ID="${DEFAULT_DISK_ID:-vdc}"
disk_id_regex="${DEFAULT_DISK_ID}"

commit_id=""
author=""
commit_date_time=""
test_date_time=""
protocol_class_input=""
ts_type=""
jdk_type=""
os_type=0
start_time=""
end_time=""
cost_time=0
m_start_time=0
m_end_time=0

# 功能：写入测试进行中的状态标记
mark_test_in_progress() {
    printf 'ontesting\n' > "${INIT_PATH}/test_type_file"
}

# 功能：在脚本退出时恢复测试类型状态标记
restore_test_type_file() {
    printf '%s\n' "${test_type}" > "${INIT_PATH}/test_type_file"
}

# 功能：初始化当前测试组合的结果指标
init_items() {
    os_list=(0)
    IP_list=(0)
    os_type=0
    jdk_type=0
    ts_type=0
    okPoint=0
    okOperation=0
    failPoint=0
    failOperation=0
    throughput=0
    Latency=0
    MIN=0
    P10=0
    P25=0
    MEDIAN=0
    P75=0
    P90=0
    P95=0
    P99=0
    P999=0
    MAX=0
    numOfSe0Level=0
    start_time=0
    end_time=0
    cost_time=0
    numOfUnse0Level=0
    dataFileSize=0
    maxNumofOpenFiles=0
    maxNumofThread=0
    errorLogSize=0
    walFileSize=0
    maxCPULoad=0
    avgCPULoad=0
    maxDiskIOOpsRead=0
    maxDiskIOOpsWrite=0
    maxDiskIOSizeRead=0
    maxDiskIOSizeWrite=0
}

# 功能：校验测试节点和操作系统列表是否一一对应
validate_matrix() {
    if [ "${#IP_list[*]}" -ne "${#os_list[*]}" ]; then
        log "IP_list和os_list数量不匹配！"
        exit 1
    fi
}

# 功能：清理控制机指定目录中的 benchmark 结果 CSV
clear_benchmark_result_csv() {
    local result_dir="$1"
    [ -d "${result_dir}" ] || return 0
    find "${result_dir}" -maxdepth 1 -type f -name '*.csv' -delete
}

# 功能：准备当前 commit 对应的 IoTDB 和 benchmark 测试目录
set_env() {
    local source_iotdb="${REPOS_PATH}/${commit_id}/apache-iotdb"

    if ! validate_iotdb_distribution_layout "${source_iotdb}"; then
        mark_environment_deployment_error "environment deployment check failed for ${source_iotdb}"
        return 1
    fi

    rm -rf -- "${TEST_INIT_PATH}"
    if ! copy_iotdb_distribution "${source_iotdb}" "${TEST_IOTDB_PATH}"; then
        return 1
    fi
    mkdir -p -- "${TEST_IOTDB_PATH}/activation"
    rm -rf -- "${BM_PATH}"/data/*
    cp -rf -- "${BM_PATH}" "${TEST_INIT_PATH}/" || return 1
    clear_benchmark_result_csv "${TEST_BM_PATH}/data/csvOutput" || return 1
    clear_benchmark_result_csv "${LOCAL_BM_RESULT_DIR}"
}

# 功能：按指定 JDK 设置 IoTDB 运行文件的 JAVA_HOME
set_java_home() {
    local JAVA_HOME_TEST="/data/atmos/jdk/$1"
    local JAVA_HOME_TEST_W="D:\\\\jdk\\\\$1"
    local config_file=""
    local -a config_files=(
        "${TEST_IOTDB_PATH}/conf/confignode-env.sh"
        "${TEST_IOTDB_PATH}/conf/datanode-env.sh"
        "${TEST_IOTDB_PATH}/sbin/start-cli.sh"
    )
    local -a config_files_w=(
        "${TEST_IOTDB_PATH}/conf/windows/confignode-env.bat"
        "${TEST_IOTDB_PATH}/conf/windows/datanode-env.bat"
        "${TEST_IOTDB_PATH}/sbin/windows/start-cli.bat"
    )
    for config_file in "${config_files[@]}"; do
        [ -f "${config_file}" ] || {
            log "缺少配置文件：${config_file}"
            exit 1
        }
        if grep -Eq '^#?[[:space:]]*export JAVA_HOME=' "${config_file}"; then
            sed -i "s|^#\?[[:space:]]*export JAVA_HOME=.*$|export JAVA_HOME=${JAVA_HOME_TEST}|g" "${config_file}"
        else
            printf '\nexport JAVA_HOME=%s\n' "${JAVA_HOME_TEST}" >> "${config_file}"
        fi
    done
    for config_file_w in "${config_files_w[@]}"; do
        [ -f "${config_file_w}" ] || {
            log "缺少配置文件：${config_file_w}"
            exit 1
        }
        sed -i "s/^@REM set JAVA_HOME=.*$/set JAVA_HOME=${JAVA_HOME_TEST_W}/g" "${config_file_w}"
	    sed -i "s/^REM set JAVA_HOME=.*$/set JAVA_HOME=${JAVA_HOME_TEST_W}/g" "${config_file_w}"
    done
}

# 功能：按指定 JDK 和测试场景修改 IoTDB 配置
modify_iotdb_config() {
    set_java_home "$1"
    set_iotdb_heap_memory 20G 6G
    apply_iotdb_profile base
}

# 功能：重启远端节点、分发测试文件并启动 IoTDB 集群
setup_env() {
    local host=""
    local i=0
    local t_wait=0

    log "开始重置环境！"
    for ((i = 1; i < ${#IP_list_all[*]}; i++)); do
        host="${IP_list_all[$i]}"
		if [ "${os_list_all[$i]}" = "WIN16" ] || [ "${os_list_all[$i]}" = "WIN22" ] ; then
            if ssh -o BatchMode=yes -o ConnectTimeout=5 Administrator@${host} "exit 0" >/dev/null 2>&1; then
                log "远端节点${host}操作系统为${os_list_all[$i]},已就绪."
                IP_list[${#IP_list[@]}]="${host}"
                os_list[${#os_list[@]}]="${os_list_all[$i]}"
            fi
		else
			if ssh -o BatchMode=yes -o ConnectTimeout=5 ${ACCOUNT}@${host} "true" >/dev/null 2>&1; then
                log "远端节点${host}操作系统为${os_list_all[$i]},已就绪."
                IP_list[${#IP_list[@]}]="${host}"
                os_list[${#os_list[@]}]="${os_list_all[$i]}"
            fi
		fi


    done
    log "远端节点就绪情况：${IP_list[*]}"
    log "远端节点就绪情况：${os_list[*]}"

    if ! stop_remote_test_processes; then
        return 1
    fi

    for ((i = 1; i < ${#IP_list[*]}; i++)); do
        host="${IP_list[$i]}"
        log "开始部署${host}！"
        log "setting env to ${host} ..."
        mv_config_file "${ts_type}"
        rm -rf -- "${TEST_INIT_PATH}/apache-iotdb/activation"
        mkdir -p -- "${TEST_INIT_PATH}/apache-iotdb/activation"
        cp -rf -- "${ATMOS_PATH}/conf/${test_type}/license/${host}" "${TEST_INIT_PATH}/apache-iotdb/activation/license"
        cp -rf -- "${ATMOS_PATH}/conf/${test_type}/env/${host}" "${TEST_INIT_PATH}/apache-iotdb/.env"
		if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
            #删除原有路径下所有
            remote_windows_reset_dir "${host}" "${TEST_INIT_PATH_W}"
            #复制
            scp -r -- "${TEST_INIT_PATH}" "${REMOTE_ACCOUNT}@${host}:D://"
		else
			ssh "${ACCOUNT}@${host}" "rm -rf ${TEST_INIT_PATH}"
			#ssh "${ACCOUNT}@${host}" "mkdir -p ${TEST_INIT_PATH}"
			scp -r -- "${TEST_INIT_PATH}" "${ACCOUNT}@${host}:${TEST_INIT_PATH}/"
		fi
    done

    sleep 3
    for ((i = 1; i < ${#IP_list[*]}; i++)); do
        host="${IP_list[$i]}"
        log "starting IoTDB on ${host} ..."
		if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
			pid3=$(remote_windows_run_task "${host}" "run_iotdb")
			sleep 20
			for ((t_wait = 0; t_wait <= 50; t_wait++)); do
				if ssh "${REMOTE_ACCOUNT}@${host}" "${TEST_IOTDB_PATH_W}\\sbin\\windows\\start-cli.bat -e \"show cluster\"" | grep -q 'Total line number = 2'; then
					log "All Nodes is ready"
					ssh "${REMOTE_ACCOUNT}@${host}" "${TEST_IOTDB_PATH_W}\\sbin\\windows\\start-cli.bat -e \"ALTER USER root SET PASSWORD '${IoTDB_PW}';\"" >/dev/null 2>&1
					break
				fi
				log "All Nodes is not ready.Please wait ..."
				sleep 3
			done
		else
		    log "starting IoTDB ConfigNode on ${host} ..."
			ssh "${ACCOUNT}@${host}" "${TEST_IOTDB_PATH}/sbin/start-confignode.sh > /dev/null 2>&1 &"
			sleep 5
			log "starting IoTDB DataNode on ${host} ..."
			ssh "${ACCOUNT}@${host}" "${TEST_IOTDB_PATH}/sbin/start-datanode.sh -H ${TEST_IOTDB_PATH}/dn_dump.hprof > /dev/null 2>&1 &"
			sleep 10
			for ((t_wait = 0; t_wait <= 50; t_wait++)); do
				if ssh "${ACCOUNT}@${host}" "${TEST_IOTDB_PATH}/sbin/start-cli.sh -e \"show cluster\" | grep -q 'Total line number = 2'"; then
					log "All Nodes is ready"
					ssh "${ACCOUNT}@${host}" "${TEST_IOTDB_PATH}/sbin/start-cli.sh -e \"ALTER USER root SET PASSWORD '${IoTDB_PW}';\"" >/dev/null 2>&1
					break
				fi
				log "All Nodes is not ready.Please wait ..."
				sleep 3
			done
		fi
        if [ "${t_wait}" -gt 50 ]; then
            log "All Nodes is not ready!"
            exit 1
        fi
    done
}

# 功能：轮询远端 benchmark 状态并在结束后执行 flush
monitor_test_status() {
    local active_nodes=$(( ${#IP_list[*]} - 1 ))
    local elapsed=0
    local finished_nodes=0
    local host=""
    local i=0
    local running_count=""

    while true; do
        elapsed=$(( $(date +%s) - m_start_time ))
        if [ "${elapsed}" -ge "${MONITOR_TIMEOUT_SECONDS}" ]; then
            log "测试失败"
            end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
            cost_time=-1
            return 1
        fi

        finished_nodes=0
        for ((i = 1; i < ${#IP_list[*]}; i++)); do
            host="${IP_list[$i]}"

			if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
				ssh "${REMOTE_ACCOUNT}@${host}" "dir ${TEST_IOTBM_PATH_W_RP}" >/dev/null 2>&1
				if [ $? -eq 0 ];then
					log "BM写入已结束:${host}"
					finished_nodes=$((finished_nodes + 1))
				else
					:
				fi
			else
				running_count="$(ssh "${ACCOUNT}@${host}" "jps | awk '/App/ {count++} END {print count + 0}'" 2>/dev/null || true)"
				if [ "${running_count}" = "1" ]; then
					:
				else
					log "BM写入已结束:${host}"
					finished_nodes=$((finished_nodes + 1))
				fi
			fi
        done

        if [ "${finished_nodes}" -ge "${active_nodes}" ]; then
			for ((i = 1; i < ${#IP_list[*]}; i++)); do
				host="${IP_list[$i]}"
                if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
                    if [ "${ts_type}" = "tablemode" ]; then
                        ssh "${REMOTE_ACCOUNT}@${host}" "${TEST_IOTDB_PATH_W}\\sbin\\windows\\start-cli.bat -u root -pw ${IoTDB_PW} -sql_dialect table -e \"flush;\"" >/dev/null 2>&1
                    else
                        ssh "${REMOTE_ACCOUNT}@${host}" "${TEST_IOTDB_PATH_W}\\sbin\\windows\\start-cli.bat -u root -pw ${IoTDB_PW} -e \"flush;\"" >/dev/null 2>&1
                    fi
                else
                    if [ "${ts_type}" = "tablemode" ]; then
                        ssh "${ACCOUNT}@${host}" "${TEST_IOTDB_PATH}/sbin/start-cli.sh -u root -pw ${IoTDB_PW} -sql_dialect table -e \"flush\"" >/dev/null 2>&1
                    else
                        ssh "${ACCOUNT}@${host}" "${TEST_IOTDB_PATH}/sbin/start-cli.sh -u root -pw ${IoTDB_PW} -e \"flush\"" >/dev/null 2>&1
                    fi
                fi
            done
            end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
            cost_time=$(( $(date +%s) - m_start_time ))
            return 0
        fi
        sleep "${MONITOR_POLL_INTERVAL_SECONDS}"
    done
}

# 功能：备份本轮测试产生的 IoTDB 和 benchmark 数据
backup_test_data() {
    local ts_value="$1"
    local os_value="$2"
    local jdk_value="$3"
    local backup_dir="${BUCKUP_PATH}/${commit_date_time}_${commit_id}_${protocol_class_input}/${ts_value}/${os_value}/${jdk_value}"
    local host=""
    local i=0

    sudo rm -rf -- "${backup_dir}"
    sudo mkdir -p -- "${backup_dir}"
    for ((i = 1; i < ${#IP_list[*]}; i++)); do
        host="${IP_list[$i]}"
        sudo mkdir -p -- "${backup_dir}/${host}/"
		if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
			ssh "${REMOTE_ACCOUNT}@${host}" "rmdir /s /q ${TEST_IOTDB_PATH_W}/data" >/dev/null 2>&1 || true
			scp -r -- "${REMOTE_ACCOUNT}@${host}:${TEST_IOTDB_PATH_W}/logs" "${backup_dir}/${host}/"
		else
			ssh "${ACCOUNT}@${host}" "rm -rf ${TEST_IOTDB_PATH}/data" >/dev/null 2>&1 || true
			scp -r -- "${ACCOUNT}@${host}:${TEST_IOTDB_PATH}/logs" "${backup_dir}/${host}/"
		fi
    done
    sudo cp -rf -- "${TEST_BM_PATH}/TestResult/" "${backup_dir}/"
}

# 功能：安装当前时间序列类型对应的 benchmark 配置
mv_config_file() {
    local current_ts_type="$1"
    local source_config="${ATMOS_PATH}/conf/${test_type}/benchmark/${current_ts_type}"

    [ -f "${source_config}" ] || {
        log "缺少benchmark配置：${source_config}"
        exit 1
    }

    rm -rf -- "${TEST_BM_PATH}/conf/config.properties"
    cp -rf -- "${source_config}" "${TEST_BM_PATH}/conf/config.properties"
}

# 功能：停止并确认远端 IoTDB 和 benchmark 进程已退出
stop_remote_test_processes() {
    local host=""
    local i=0
    local quoted_iotdb_path=""
    local remote_output=""
    local failed=0

    for ((i = 1; i < ${#IP_list[*]}; i++)); do
        host="${IP_list[$i]}"
		if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
			if ! remote_output="$(ssh "${REMOTE_ACCOUNT}@${host}" "powershell -NoProfile -Command -" 2>&1 <<'POWERSHELL'
$ErrorActionPreference = 'Stop'
$stopScript = 'D:\first-rest-test\apache-iotdb\sbin\windows\stop-standalone.bat'
if (Test-Path $stopScript) {
    & $stopScript *> $null
}

$jps = Get-ChildItem -Path 'D:\jdk' -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'bin\jps.exe' } |
    Where-Object { Test-Path $_ } |
    Select-Object -First 1
if (-not $jps) {
    Write-Error 'jps.exe not found under D:\jdk'
    exit 2
}

$pids = @(& $jps -l | ForEach-Object {
    if ($_ -match '^\s*(\d+)\s+(\S+)' -and $matches[2] -match '(DataNode|ConfigNode|IoTDB|App)$') {
        [int]$matches[1]
    }
})
foreach ($processId in $pids) {
    Stop-Process -Id $processId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 2
$remaining = @(& $jps -l | Where-Object {
    $_ -match '^\s*\d+\s+\S*(DataNode|ConfigNode|IoTDB|App)$'
})
if ($remaining.Count -gt 0) {
    Write-Error ("IoTDB or benchmark processes are still running: " + ($remaining -join ', '))
    exit 1
}
POWERSHELL
)"; then
				log "failed to stop or verify IoTDB and iot-benchmark on ${host}: ${remote_output:-remote cleanup command failed}"
				failed=1
				continue
			fi
		else
			printf -v quoted_iotdb_path '%q' "${TEST_IOTDB_PATH}"
			if ! remote_output="$(ssh "${ACCOUNT}@${host}" "bash -s -- ${quoted_iotdb_path}" 2>&1 <<'BASH'
iotdb_path="$1"
java_home="${JAVA_HOME:-}"
if [ -z "${java_home}" ]; then
    for env_file in "${iotdb_path}/conf/confignode-env.sh" "${iotdb_path}/conf/datanode-env.sh"; do
        [ -f "${env_file}" ] || continue
        java_home="$(sed -n 's/^[[:space:]]*export JAVA_HOME=//p' "${env_file}" | tail -n 1)"
        [ -n "${java_home}" ] && break
    done
fi

jps_bin="$(command -v jps 2>/dev/null || true)"
if [ -z "${jps_bin}" ] && [ -n "${java_home}" ] && [ -x "${java_home}/bin/jps" ]; then
    jps_bin="${java_home}/bin/jps"
fi
if [ -z "${jps_bin}" ]; then
    for candidate in /data/atmos/jdk/*/bin/jps /data/atmos/zk_test/jdk/*/bin/jps; do
        if [ -x "${candidate}" ]; then
            jps_bin="${candidate}"
            break
        fi
    done
fi
if [ -z "${jps_bin}" ]; then
    printf '%s\n' 'jps is required to verify remote Java processes' >&2
    exit 2
fi
if [ -z "${java_home}" ]; then
    java_home="${jps_bin%/bin/jps}"
fi
export JAVA_HOME="${java_home}"
export PATH="$(dirname "${jps_bin}"):${PATH}"

if [ -x "${iotdb_path}/sbin/stop-standalone.sh" ]; then
    "${iotdb_path}/sbin/stop-standalone.sh" >/dev/null 2>&1 || true
fi

process_pids="$("${jps_bin}" | awk '$2 ~ /^(DataNode|ConfigNode|IoTDB|App)$/ {print $1}')"
if [ -n "${process_pids}" ]; then
    kill -TERM ${process_pids} 2>/dev/null || true
fi

for attempt in 1 2 3 4 5 6 7 8 9 10; do
    remaining="$("${jps_bin}" | awk '$2 ~ /^(DataNode|ConfigNode|IoTDB|App)$/ {print $2}')"
    [ -z "${remaining}" ] && exit 0
    sleep 2
done

process_pids="$("${jps_bin}" | awk '$2 ~ /^(DataNode|ConfigNode|IoTDB|App)$/ {print $1}')"
if [ -n "${process_pids}" ]; then
    kill -KILL ${process_pids} 2>/dev/null || true
    sleep 2
fi
remaining="$("${jps_bin}" | awk '$2 ~ /^(DataNode|ConfigNode|IoTDB|App)$/ {print $2}')"
[ -z "${remaining}" ] && exit 0
printf 'IoTDB or benchmark processes are still running: %s\n' "${remaining}" >&2
exit 1
BASH
)"; then
				log "failed to stop or verify IoTDB and iot-benchmark on ${host}: ${remote_output:-remote cleanup command failed}"
				failed=1
				continue
			fi
		fi
		log "IoTDB and iot-benchmark are stopped on ${host}"
    done
    return "${failed}"
}

# 功能：在所有远端节点启动 benchmark 写入进程
start_remote_benchmarks() {
    local host=""
    local i=0
    local failed=0

    for ((i = 1; i < ${#IP_list[*]}; i++)); do
        host="${IP_list[$i]}"
        log "开始写入！"
		if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
			if ! remote_windows_run_task "${host}" "run_test" >/dev/null 2>&1; then
				log "failed to start iot-benchmark on ${host}"
				failed=1
			fi
		else
			if ! ssh "${ACCOUNT}@${host}" "cd ${TEST_BM_PATH} && nohup ${TEST_BM_PATH}/benchmark.sh > /dev/null 2>&1 </dev/null &" >/dev/null 2>&1; then
				log "failed to start iot-benchmark on ${host}"
				failed=1
			fi
		fi
    done
    return "${failed}"
}

# 功能：解析单个节点的 benchmark 结果并写入 MySQL
insert_node_result() {
    local node_index="$1"
    local host="${IP_list[$node_index]}"
    local os_name="${os_list[$node_index]}"
    local csv_output_file=""
    local insert_sql=""

    collect_standard_monitor_snapshot "${host}" "$((m_end_time - m_start_time))"
    okOperation=0
    okPoint=0
    failOperation=0
    failPoint=0
    throughput=0
    Latency=0
    MIN=0
    P10=0
    P25=0
    MEDIAN=0
    P75=0
    P90=0
    P95=0
    P99=0
    P999=0
    MAX=0

    csv_output_file="$(find "${LOCAL_BM_RESULT_DIR}" -maxdepth 1 -type f -name '*result.csv' -print -quit 2>/dev/null || true)"
    if [ -n "${csv_output_file}" ]; then
        read -r okOperation okPoint failOperation failPoint throughput <<< "$(awk -F, '/^INGESTION/ {print $2,$3,$4,$5,$6; exit}' "${csv_output_file}")"
        read -r Latency MIN P10 P25 MEDIAN P75 P90 P95 P99 P999 MAX <<< "$(awk -F, '/^INGESTION/ {count++; if (count == 2) print $2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12}' "${csv_output_file}")"
    fi

    insert_sql="insert into ${TABLENAME} (commit_date_time,test_date_time,commit_id,author,os_type,jdk_type,ts_type,okPoint,okOperation,failPoint,failOperation,throughput,Latency,MIN,P10,P25,MEDIAN,P75,P90,P95,P99,P999,MAX,numOfSe0Level,start_time,end_time,cost_time,numOfUnse0Level,dataFileSize,maxNumofOpenFiles,maxNumofThread,errorLogSize,walFileSize,avgCPULoad,maxCPULoad,maxDiskIOSizeRead,maxDiskIOSizeWrite,maxDiskIOOpsRead,maxDiskIOOpsWrite,remark) values(${commit_date_time},${test_date_time},'${commit_id}','${author}','${os_name}','${jdk_type}','${ts_type}',${okPoint},${okOperation},${failPoint},${failOperation},${throughput},${Latency},${MIN},${P10},${P25},${MEDIAN},${P75},${P90},${P95},${P99},${P999},${MAX},${numOfSe0Level},'${start_time}','${end_time}',${cost_time},${numOfUnse0Level},${dataFileSize},${maxNumofOpenFiles},${maxNumofThread},${errorLogSize},${walFileSize},${avgCPULoad},${maxCPULoad},${maxDiskIOSizeRead},${maxDiskIOSizeWrite},${maxDiskIOOpsRead},${maxDiskIOOpsWrite},${protocol_class_input})"
    mysql -h"${MYSQLHOSTNAME}" -P"${PORT}" -u"${USERNAME}" -p"${MYSQL_PASSWORD}" "${DBNAME}" -e "${insert_sql}"
}

# 功能：执行单个 protocol、时间序列和 JDK 组合的完整测试
test_operation() {
    protocol_class_input=$1
    ts_type=$2
    jdk_type=$3
    local i=0

    log "开始测试${ts_type}时间序列！"
    if ! set_env; then
        return 1
    fi
    modify_iotdb_config "${jdk_type}"
    case "${protocol_class_input}" in
        111)
            set_protocol_class 111
            ;;
        222)
            set_protocol_class 222
            ;;
        223)
            set_protocol_class 223
            ;;
        211)
            set_protocol_class 211
            ;;
        224)
            set_protocol_class 224
            ;;
        *)
            log "协议设置错误！"
            return 1
            ;;
    esac

    if ! setup_env; then
        log "环境重置失败，跳过 ${ts_type} / ${jdk_type} 测试"
        return 1
    fi
    sleep 60
    if ! start_remote_benchmarks; then
        log "Benchmark 启动失败，跳过 ${ts_type} / ${jdk_type} 测试"
        stop_remote_test_processes || true
        return 1
    fi
    start_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
    m_start_time=$(date +%s)
    sleep 100
    monitor_test_status
    if [ "${cost_time}" = "-1" ]; then
        stop_remote_test_processes
        return 1
    fi

    m_end_time=$(date +%s)
    mkdir -p -- "${LOCAL_BM_RESULT_DIR}" || return 1
    for ((i = 1; i < ${#IP_list[*]}; i++)); do
        clear_benchmark_result_csv "${LOCAL_BM_RESULT_DIR}" || return 1

		if [ "${os_list[$i]}" = "WIN16" ] || [ "${os_list[$i]}" = "WIN22" ] ; then
			scp -r -- "${REMOTE_ACCOUNT}@${IP_list[$i]}:${TEST_IOTBM_PATH_W_RP}" "${LOCAL_BM_RESULT_DIR}/"
		else
			scp -r -- "${ACCOUNT}@${IP_list[$i]}:${TEST_BM_PATH}/data/csvOutput/*result.csv" "${LOCAL_BM_RESULT_DIR}/"
		fi
        insert_node_result "${i}"
    done

    if ! stop_remote_test_processes; then
        return 1
    fi
    backup_test_data "${ts_type}" "${os_type}" "${jdk_type}"
}

# 功能：按指定条件获取一条测试任务
fetch_commit_task() {
    local where_clause="$1"
    local query_sql=""
    local result_string=""

    query_sql="SELECT commit_id, author, commit_date_time FROM ${TASK_TABLENAME} WHERE ${where_clause} ORDER BY commit_date_time desc limit 1"
    result_string="$(mysql -N -B -h"${MYSQLHOSTNAME}" -P"${PORT}" -u"${USERNAME}" -p"${MYSQL_PASSWORD}" "${DBNAME}" -e "${query_sql}")"
    if [ -z "${result_string}" ]; then
        return 1
    fi

    commit_id="$(printf '%s\n' "${result_string}" | awk -F'\t' 'NR == 1 {print $1}')"
    author="$(printf '%s\n' "${result_string}" | awk -F'\t' 'NR == 1 {print $2}')"
    commit_date_time="$(printf '%s\n' "${result_string}" | awk -F'\t' 'NR == 1 {gsub(/[- :]/, "", $3); print $3}')"
}

# 功能：更新测试任务状态
update_task_status() {
    local task_state="$1"
    local where_clause="${2:-commit_id = '${commit_id}'}"
    local update_sql=""
    local status_guard=""

    if [ "${task_state}" != "SErr" ]; then
        status_guard=" and coalesce(${test_type}, '') <> 'SErr'"
    fi
    update_sql="update ${TASK_TABLENAME} set ${test_type} = '${task_state}' where ${where_clause}${status_guard}"
    mysql -h"${MYSQLHOSTNAME}" -P"${PORT}" -u"${USERNAME}" -p"${MYSQL_PASSWORD}" "${DBNAME}" -e "${update_sql}"
}

check_password
mkdir -p "${INIT_PATH}"
trap restore_test_type_file EXIT
mark_test_in_progress
validate_matrix
check_standard_benchmark_version
if ! fetch_commit_task "${test_type} = 'retest'"; then
    if ! fetch_commit_task "${test_type} is NULL"; then
        sleep 60
        exit 0
    fi
fi

validate_claimed_iotdb_distribution || exit 0

update_task_status "ontesting"
log "当前版本${commit_id}未执行过测试，即将编译后启动"
test_date_time=$(date +%Y%m%d%H%M%S)
task_failed=0
for protocol in "${protocol_list[@]}"; do
    for jdk in "${jdk_list[@]}"; do
        for ts in "${ts_list[@]}"; do
            init_items
            log "开始测试${protocol}协议下的${ts}时间序列在${jdk}环境下写入吞吐！"
            if ! test_operation "${protocol}" "${ts}" "${jdk}"; then
                task_failed=1
                break 3
            fi
            clear_benchmark_result_csv "${LOCAL_BM_RESULT_DIR}" || exit 1
        done
    done
done
log "本轮测试${test_date_time}已结束."
if [ "${task_failed}" -eq 0 ]; then
    update_task_status "done"
    update_task_status "skip" "${test_type} is NULL and commit_date_time < '${commit_date_time}'"
else
    update_task_status "RError"
fi
