#!/usr/bin/env bash
# 场景名称：双集群写入测试
# 测试目的：验证双集群环境下写入负载运行期间的数据处理和集群协同表现。
# 具体步骤：
# 步骤一：准备两个集群节点及远程执行环境。
# 步骤二：部署并启动双集群 IoTDB 服务。
# 步骤三：调用兼容场景实现执行写入测试。
# 步骤四：收集测试运行状态和结果数据。
# 步骤五：完成任务状态更新及测试现场收尾。
set -o pipefail

TEST_TYPE="cluster_insert_2"
REMOTE_EXTRA_SAFE_ROOTS="${REMOTE_EXTRA_SAFE_ROOTS:-/data/datanode:/data1/datanode:/ssd/datanode}"
REMOTE_CLEAR_ROOTS="${REMOTE_CLEAR_ROOTS:-/data/datanode:/data1/datanode:/ssd/datanode}"
CLUSTER_CREATE_QA_USER=0

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/cluster_insert.sh"

protocol_class=(0 org.apache.iotdb.consensus.simple.SimpleConsensus org.apache.iotdb.consensus.ratis.RatisConsensus org.apache.iotdb.consensus.iot.IoTConsensus org.apache.iotdb.consensus.iot.IoTConsensusV2)
protocol_list=(111 223 222 224)
IP_list=(0 11.101.17.211 11.101.17.212 11.101.17.213 11.101.17.214 11.101.17.215)
D_IP_list=(0 11.101.17.211 11.101.17.212 11.101.17.213 11.101.17.214 11.101.17.215)
C_IP_list=(0 11.101.17.211 11.101.17.212 11.101.17.213 11.101.17.214 11.101.17.215)
B_IP_list=(0 11.101.17.211)
config_node_config_nodes=(0 11.101.17.211:10710 11.101.17.211:10710 11.101.17.211:10710)
data_node_config_nodes=(0 11.101.17.211:10710 11.101.17.212:10710 11.101.17.213:10710)
Control=11.101.17.210
TABLENAME="ex_cluster_insert_2"
TABLENAME_T="ex_cluster_insert_2_T"
TABLENAME_QUERY="ex_cluster_insert_2_query"
TABLENAME_QUERY_T="ex_cluster_insert_2_query_T"
CLUSTER_NAME="Apache-IoTDB-2"

# 功能：为双集群写入测试调整 IoTDB 内存、集群名、监控和数据目录配置
modify_iotdb_config() {
	#修改IoTDB的配置
	sed -i "s/^#ON_HEAP_MEMORY=\"2G\".*$/ON_HEAP_MEMORY=\"20G\"/g" ${TEST_DATANODE_PATH}/conf/datanode-env.sh
	sed -i "s/^#ON_HEAP_MEMORY=\"2G\".*$/ON_HEAP_MEMORY=\"6G\"/g" ${TEST_CONFIGNODE_PATH}/conf/confignode-env.sh
	#清空配置文件
	# echo "只保留要修改的参数" > ${TEST_DATANODE_PATH}/conf/iotdb-system.properties
	#关闭影响写入性能的其他功能
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "enable_seq_space_compaction" "false"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "enable_unseq_space_compaction" "false"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "enable_cross_space_compaction" "false"
	#修改集群名称
	set_iotdb_property "${TEST_CONFIGNODE_PATH}/conf/iotdb-system.properties" "cluster_name" "Apache-IoTDB-2"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "cluster_name" "Apache-IoTDB-2"
	#添加启动监控功能
	set_iotdb_property "${TEST_CONFIGNODE_PATH}/conf/iotdb-system.properties" "cn_enable_metric" "true"
	set_iotdb_property "${TEST_CONFIGNODE_PATH}/conf/iotdb-system.properties" "cn_enable_performance_stat" "true"
	set_iotdb_property "${TEST_CONFIGNODE_PATH}/conf/iotdb-system.properties" "cn_metric_reporter_list" "PROMETHEUS"
	set_iotdb_property "${TEST_CONFIGNODE_PATH}/conf/iotdb-system.properties" "cn_metric_level" "ALL"
	set_iotdb_property "${TEST_CONFIGNODE_PATH}/conf/iotdb-system.properties" "cn_metric_prometheus_reporter_port" "9081"
	#添加启动监控功能
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_enable_metric" "true"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_enable_performance_stat" "true"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_metric_reporter_list" "PROMETHEUS"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_metric_level" "ALL"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_metric_prometheus_reporter_port" "9091"
	#添加多路径
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_data_dirs" "/data/datanode/data,/data1/datanode/data"
	set_iotdb_property "${TEST_DATANODE_PATH}/conf/iotdb-system.properties" "dn_wal_dirs" "/ssd/datanode/wal"
}

# 功能：轮询远程 Benchmark 进程，处理完成状态与超时结果
monitor_test_status() {
	while true; do
		flag=0
		for (( j = 1; j <= 1; j++ ))
		do
			str1=$(ssh ${ACCOUNT}@${B_IP_list[${j}]} "jps | grep -w App | grep -v grep | wc -l" 2>/dev/null)
			if [ "$str1" = "1" ]; then
				log "测试未结束:${B_IP_list[${j}]}"  > /dev/null 2>&1 &
			else
				log "测试已结束:${B_IP_list[${j}]}"
				flag=$[${flag}+1]
			fi
		done
		now_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
		t_time=$(($(date +%s -d "${now_time}") - $(date +%s -d "${start_time}")))
		if [ $t_time -ge 6000 ]; then
			log "测试失败"
			end_time=-1
			cost_time=-1
			remote_reset_dir "${B_IP_list[1]}" "${BM_PATH}/data/csvOutput"
			ssh ${ACCOUNT}@${B_IP_list[1]} "touch ${BM_PATH}/data/csvOutput/Stuck_result.csv"
			array1="INGESTION ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1 ,-1"
			for ((i=0;i<100;i++))
			do
				ssh ${ACCOUNT}@${B_IP_list[1]} "echo $array1 >> ${BM_PATH}/data/csvOutput/Stuck_result.csv"
			done
			break
		fi
		if [ "$flag" = "1" ]; then
			end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
			cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
			break
		fi
	done
}

# 功能：隔离执行一种数据模型、写入模式和共识协议的测试
test_operation() {
	run_isolated_case test_operation_impl "$@"
}

# 功能：部署双集群写入负载、监控运行过程并记录测试结果
test_operation_impl() {
	ts_type=$1
	data_type=$2
	protocol_class=$3
	log "开始测试${ts_type}时间序列！"
	#复制当前程序到执行位置
	if ! set_env; then
		return 1
	fi
	modify_iotdb_config
	if [ "${protocol_class}" = "111" ]; then
		set_protocol_class 1 1 1
	elif [ "${protocol_class}" = "222" ]; then
		set_protocol_class 2 2 2
	elif [ "${protocol_class}" = "223" ]; then
		set_protocol_class 2 2 3
    elif [ "${protocol_class}" = "211" ]; then
        set_protocol_class 2 1 1
    elif [ "${protocol_class}" = "224" ]; then
        set_protocol_class 2 2 4
	else
		log "协议设置错误！"
		return
	fi
	
	install_benchmark_case_config "$(config_build_case_id model "${ts_type}" data "${data_type}")"
	apply_benchmark_overrides "${BM_PATH}" "HOST=${D_IP_list[1]}"
	setup_nCmD -c3 -d5 -t1
		
	log "测试开始！"
	start_time=`date -d today +"%Y-%m-%d %H:%M:%S"`
	m_start_time=$(date +%s)

	#等待1分钟
	sleep 60
	monitor_test_status
	m_end_time=$(date +%s)
	#测试结果收集写入数据库
	if [ ! -d "${BM_PATH}/TestResult/csvOutput/" ]; then
		mkdir -p ${BM_PATH}/TestResult/csvOutput/
	fi
	rm -rf -- "${BM_PATH:?}/TestResult/csvOutput/"*
	scp -r ${ACCOUNT}@${B_IP_list[1]}:${BM_PATH}/data/csvOutput/*result.csv ${BM_PATH}/TestResult/csvOutput/
	case_id="$(backup_build_case_id protocol "${protocol_class}" model "${ts_type}" data "${data_type}" workload cluster)"
	backup_begin_case "${case_id}" || return 1
	for ((j = 1; j <= 5; j++)); do
		#收集启动后基础监控数据
		collect_monitor_data ${j}
		csvOutputfile=${BM_PATH}/TestResult/csvOutput/*result.csv
		read okOperation okPoint failOperation failPoint throughput <<<$(cat ${csvOutputfile} | grep ^INGESTION | sed -n '1,1p' | awk -F, '{print $2,$3,$4,$5,$6}')
		read Latency MIN P10 P25 MEDIAN P75 P90 P95 P99 P999 MAX <<<$(cat ${csvOutputfile} | grep ^INGESTION | sed -n '2,2p' | awk -F, '{print $2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12}')
		#cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		node_id=${j}
		insert_sql="insert into ${TABLENAME} (commit_date_time,test_date_time,commit_id,author,node_id,ts_type,okPoint,okOperation,failPoint,failOperation,throughput,Latency,MIN,P10,P25,MEDIAN,P75,P90,P95,P99,P999,MAX,numOfSe0Level,start_time,end_time,cost_time,numOfUnse0Level,dataFileSize,maxNumofOpenFiles,maxNumofThread,walFileSize,avgCPULoad,maxCPULoad,maxDiskIOSizeRead,maxDiskIOSizeWrite,maxDiskIOOpsRead,maxDiskIOOpsWrite,remark,protocol) values(${commit_date_time},${test_date_time},'${commit_id}','${author}',${node_id},'${ts_type}',${okPoint},${okOperation},${failPoint},${failOperation},${throughput},${Latency},${MIN},${P10},${P25},${MEDIAN},${P75},${P90},${P95},${P99},${P999},${MAX},${numOfSe0Level},'${start_time}','${end_time}',${cost_time},${numOfUnse0Level},${dataFileSize},${maxNumofOpenFiles},${maxNumofThread},${walFileSize},${avgCPULoad},${maxCPULoad},${maxDiskIOSizeRead},${maxDiskIOSizeWrite},${maxDiskIOOpsRead},${maxDiskIOOpsWrite},'${data_type}','${protocol_class}')"
		mysql_exec "${insert_sql}"
		
		backup_add_remote "${C_IP_list[${j}]}" "${TEST_CONFIGNODE_PATH}/logs" confignode-logs optional
		backup_add_remote "${D_IP_list[${j}]}" "${TEST_DATANODE_PATH}/logs" datanode-logs optional
		backup_add_remote "${D_IP_list[${j}]}" "${TEST_DATANODE_PATH}/dn_dump.hprof" datanode-dump.hprof optional
		backup_add_remote "${C_IP_list[${j}]}" "${TEST_CONFIGNODE_PATH}/cn_dump.hprof" confignode-dump.hprof optional
	done
	
	if  [ "${data_type}" = "unseq_rw" ] || [ "${data_type}" = "seq_rw" ] || [ "${data_type}" = "unseq_rw_2" ] || [ "${data_type}" = "seq_rw_2" ]; then
		csvOutputfile=${BM_PATH}/TestResult/csvOutput/*result.csv
		for (( i = 0; i < ${#query_type_csv[*]}; i++ ))
		do
			read okOperation okPoint failOperation failPoint throughput <<<$(cat ${csvOutputfile} | grep ^${query_type_csv[${i}]} | sed -n '1,1p' | awk -F, '{print $2,$3,$4,$5,$6}')
			read Latency MIN P10 P25 MEDIAN P75 P90 P95 P99 P999 MAX <<<$(cat ${csvOutputfile} | grep ^${query_type_csv[${i}]} | sed -n '2,2p' | awk -F, '{print $2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12}')
			node_id=1
			insert_sql="insert into ${TABLENAME_QUERY} (commit_date_time,test_date_time,commit_id,author,node_id,ts_type,okPoint,okOperation,failPoint,failOperation,throughput,Latency,MIN,P10,P25,MEDIAN,P75,P90,P95,P99,P999,MAX,numOfSe0Level,start_time,end_time,cost_time,numOfUnse0Level,dataFileSize,maxNumofOpenFiles,maxNumofThread,walFileSize,avgCPULoad,maxCPULoad,maxDiskIOSizeRead,maxDiskIOSizeWrite,maxDiskIOOpsRead,maxDiskIOOpsWrite,remark,protocol,query_type) values(${commit_date_time},${test_date_time},'${commit_id}','${author}',${node_id},'${ts_type}',${okPoint},${okOperation},${failPoint},${failOperation},${throughput},${Latency},${MIN},${P10},${P25},${MEDIAN},${P75},${P90},${P95},${P99},${P999},${MAX},${numOfSe0Level},'${start_time}','${end_time}',${cost_time},${numOfUnse0Level},${dataFileSize},${maxNumofOpenFiles},${maxNumofThread},${walFileSize},${avgCPULoad},${maxCPULoad},${maxDiskIOSizeRead},${maxDiskIOSizeWrite},${maxDiskIOOpsRead},${maxDiskIOOpsWrite},'${data_type}','${protocol_class}','${query_type_name[${i}]}')"
			mysql_exec "${insert_sql}"
		done
	fi
	
	backup_add benchmark "${BM_PATH}/TestResult/csvOutput" csv optional
	backup_add_remote "${B_IP_list[1]}" "${BM_PATH}/logs" benchmark-logs optional
	backup_finish_case completed
}

# 功能：检查运行环境并按配置编排双集群写入测试
main() {
	ensure_runtime_dependencies
	check_password
    trap restore_test_type_file EXIT
printf 'ontesting\n' > "${INIT_PATH}/test_type_file"
log "开始从MySQL领取${TEST_TYPE}任务"
if ! claim_next_task; then
	log "MySQL中没有符合条件的${TEST_TYPE}任务"
	sleep 60s
else
	log "当前版本${commit_id}未执行过测试，即将编译后启动"
	if [ "${author}" != "Timecho" ]; then
		TABLENAME=${TABLENAME}
		TABLENAME_QUERY=${TABLENAME_QUERY}
	else
		TABLENAME=${TABLENAME_T}
		TABLENAME_QUERY=${TABLENAME_QUERY_T}
	fi
	init_items
	test_date_time=`date +%Y%m%d%H%M%S`
	if [ "${author}" = "FLOW" ]; then
		log "FLOW author: only run minimal cluster insert tests"
		test_operation common seq_w 223
		test_operation aligned seq_w 223
		test_operation tablemode seq_w 223
		TASK_SKIP_OLDER_COMMITS=1
		[ "${author}" != "Timecho" ] || TASK_SKIP_OLDER_COMMITS=0
		finish_task_success
		return
	fi
	########优先测试
	log "开始测试普通时间序列顺序写入！"
	test_operation common seq_w 223
	log "开始测试对齐时间序列顺序写入！"
	test_operation aligned seq_w 223
	#test_operation aligned seq_w 222
	test_operation aligned seq_w 224
	log "开始测试表模型时间序列顺序写入！"
	test_operation tablemode seq_w 223
	###############################普通时间序列###############################
	#echo "开始测试普通时间序列顺序写入！"
	#test_operation common seq_w 223
	log "开始测试普通时间序列乱序写入！"
	test_operation common unseq_w 223
	#echo "开始测试普通时间序列顺序读写混合！"
	#test_operation common seq_rw 223
	#echo "开始测试普通时间序列乱序读写混合！"
	#test_operation common unseq_rw 223
	###############################对齐时间序列###############################
	#echo "开始测试对齐时间序列顺序写入！"
	#test_operation aligned seq_w 223
	#test_operation aligned seq_w 222
	log "开始测试对齐时间序列乱序写入！"
	test_operation aligned unseq_w 223
	#test_operation aligned unseq_w 222
	test_operation aligned unseq_w 224
	log "开始测试对齐时间序列顺序读写混合！"
	test_operation aligned seq_rw 223
	log "开始测试对齐时间序列乱序读写混合！"
	test_operation aligned unseq_rw 223
	###############################模板时间序列###############################
	#echo "开始测试模板时间序列顺序写入！"
	#test_operation template seq_w 223
	#echo "开始测试模板时间序列乱序写入！"
	#test_operation template unseq_w 223
	#echo "开始测试模板时间序列顺序读写混合！"
	#test_operation template seq_rw 223
	#echo "开始测试模板时间序列乱序读写混合！"
	#test_operation template unseq_rw 223
	###############################对齐模板时间序列###############################
	#echo "开始测试对齐模板时间序列顺序写入！"
	#test_operation tempaligned seq_w 223
	#echo "开始测试对齐模板时间序列乱序写入！"
	#test_operation tempaligned unseq_w 223
	#echo "开始测试对齐模板时间序列顺序读写混合！"
	#test_operation tempaligned seq_rw 223
	#echo "开始测试对齐模板时间序列乱序读写混合！"
	#test_operation tempaligned unseq_rw 223	
	###############################表模型时间序列###############################
	#echo "开始测试表模型时间序列顺序写入！"
	#test_operation tablemode seq_w 223
	log "开始测试表模型时间序列乱序写入！"
	test_operation tablemode unseq_w 223
	log "开始测试表模型时间序列顺序读写混合！"
	test_operation tablemode seq_rw 223
	log "开始测试表模型时间序列乱序读写混合！"
	test_operation tablemode unseq_rw 223
	###############################表模型(宽表)时间序列###############################
	echo "开始测试表模型（宽表）时间序列顺序写入！"
	test_operation tablemode seq_w_2 223
	log "开始测试表模型（宽表）时间序列乱序写入！"
	test_operation tablemode unseq_w_2 223
	log "开始测试表模型（宽表）时间序列顺序读写混合！"
	test_operation tablemode seq_rw_2 223
	log "开始测试表模型（宽表）时间序列乱序读写混合！"
	test_operation tablemode unseq_rw_2 223
	###############################测试完成###############################
	log "本轮测试${test_date_time}已结束."
	TASK_SKIP_OLDER_COMMITS=1
	[ "${author}" != "Timecho" ] || TASK_SKIP_OLDER_COMMITS=0
	finish_task_success
fi
    printf '%s\n' "${TEST_TYPE}" > "${INIT_PATH}/test_type_file"
}

main "$@"
