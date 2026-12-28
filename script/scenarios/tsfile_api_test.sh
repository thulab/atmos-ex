#!/usr/bin/env bash
# 场景名称：tsfile api test
# 测试目的：验证 TsFile API 的数据读写能力。
# 具体步骤：
# 步骤一：准备测试所需的 IoTDB 环境、配置和数据。
# 步骤二：部署并启动目标 IoTDB 服务及相关测试工具。
# 步骤三：调用当前场景实现执行指定测试负载。
# 步骤四：监控测试过程并收集运行状态和结果数据。
# 步骤五：保存测试结果、更新任务状态并清理测试现场。
set -o pipefail

#登录用户名
ACCOUNT=root
TEST_TYPE="${TEST_TYPE:-tsfile_api_test}"
#初始环境存放路径
#网络出口：优先直连 GitHub；直连不可用时回落到内网代理，代理也不可用时保持直连
if timeout 10 env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
	git ls-remote --heads https://github.com/apache/tsfile.git develop >/dev/null 2>&1; then
	unset HTTP_PROXY HTTPS_PROXY http_proxy https_proxy
elif timeout 10 env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
	HTTP_PROXY=http://172.20.31.76:7890 HTTPS_PROXY=http://172.20.31.76:7890 \
	git ls-remote --heads https://github.com/apache/tsfile.git develop >/dev/null 2>&1; then
	export HTTP_PROXY="http://172.20.31.76:7890"
	export HTTPS_PROXY="${HTTP_PROXY}"
fi
INIT_PATH="${INIT_PATH:-/data/atmos/zk_test}"
ATMOS_PATH=${INIT_PATH}/atmos-ex
TSFILE_PATH=${INIT_PATH}/tsfile
JAVA_TOOL_PATH=${INIT_PATH}/java-tsfile-api-test
CPP_TOOL_PATH=${INIT_PATH}/cpp-tsfile-api-test
PYTHON_TOOL_PATH=${INIT_PATH}/python-tsfile-api-test
GO_TOOL_PATH=${INIT_PATH}/go-tsfile-api-test
BK_PATH=${INIT_PATH}/tsfile_api_test_report
#TsFile C++依赖离线缓存：预置依赖归档（维护脚本 script/common/prewarm_tsfile_deps.sh）
#缓存目录存在且已有归档时，Cpp/Python 构建启用离线依赖模式，避免联网下载依赖超时
TSFILE_DEPS_CACHE="${TSFILE_DEPS_CACHE:-${INIT_PATH}/deps-local}"
TSFILE_DEPS_OPTS=""
if [ -d "${TSFILE_DEPS_CACHE}" ] && compgen -G "${TSFILE_DEPS_CACHE}/*.tar.gz" >/dev/null; then
	TSFILE_DEPS_OPTS="-Dtsfile.dependency.cache=${TSFILE_DEPS_CACHE} -Dtsfile.dependency.offline=true"
fi
#测试数据运行路径
TEST_INIT_PATH="${TEST_INIT_PATH:-/data/qa}"
TEST_JAVA_TOOL_PATH=${TEST_INIT_PATH}/java-tsfile-api-test
TEST_CPP_TOOL_PATH=${TEST_INIT_PATH}/cpp-tsfile-api-test
TEST_PYTHON_TOOL_PATH=${TEST_INIT_PATH}/python-tsfile-api-test
TEST_GO_TOOL_PATH=${TEST_INIT_PATH}/go-tsfile-api-test
############mysql信息##########################
MYSQL_HOST="${MYSQL_HOST:-111.200.37.158}"
MYSQL_PORT="${MYSQL_PORT:-13306}"
MYSQL_USERNAME="${MYSQL_USERNAME:-iotdbatm}"
MYSQL_PASSWORD="${ATMOS_DB_PASSWORD:-}"
DBNAME="${DBNAME:-QA_ATM}"
TABLENAME="tsfile_api_test" #数据库中用例表的名称
if [ -z "${MYSQL_PASSWORD}" ]; then
	printf '[ERROR] ATMOS_DB_PASSWORD is required\n' >&2
	exit 1
fi
for required_command in awk date mysql sed; do
	if ! command -v "${required_command}" >/dev/null 2>&1; then
		printf '[ERROR] required command not found: %s\n' "${required_command}" >&2
		exit 1
	fi
done
unset required_command
# 功能：重置当前测试用例使用的指标和运行状态
init_scenario_state() {
############定义监控采集项初始值##########################
tests_num=0
errors_num=0
failures_num=0
skipped_num=0
successRate=0
flag=0
}
# 功能：执行指定语言、接口或测试场景
test_java_tsfile_api_test() { # 测试Java
	# 拷贝Java工具到测试路径
	if [ ! -d "${TEST_JAVA_TOOL_PATH}" ]; then
		mkdir -p ${TEST_JAVA_TOOL_PATH}
	else
		rm -rf -- "${TEST_JAVA_TOOL_PATH}"
		mkdir -p ${TEST_JAVA_TOOL_PATH}
	fi
	cp -rf ${JAVA_TOOL_PATH}/* ${TEST_JAVA_TOOL_PATH}/
	# 解析产品版本并编译安装 TsFile JAR（java 工具 pom 的 tsfile 依赖为 ${tsfile.version} 占位，需构建产品 JAR 后注入）
	tsfile_ver=$(python3 -c "import xml.etree.ElementTree as ET;root=ET.parse('${TSFILE_PATH}/pom.xml').getroot();vals=[e.text for e in list(root) if e.tag.split('}')[-1]=='version'];print(vals[0] if vals else '')" 2>/dev/null)
	log "编译TsFile JAR（版本：${tsfile_ver}）"
	cd "${TSFILE_PATH}" || return 1
	compile_ts=$(timeout 1800s bash -c "mvn clean install -P with-java -DskipTests -Dspotless.check.skip=true")
	if [ $? -ne 0 ]
	then
		log "编译TsFile JAR失败，写入负值测试结果！"
		tests_num=-2
		errors_num=-2
		failures_num=-2
		skipped_num=-2
		successRate=-2
		insert_sql_java="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'JAVA')"
		mysql_exec "${insert_sql_java}"
		return 1
	fi
	# 编译工具
	cd "${TEST_JAVA_TOOL_PATH}" || return 1
	compile=$(timeout 300s mvn -Dtsfile.version="${tsfile_ver}" clean install -P with-java -DskipTests)
	if [ $? -eq 0 ]
	then
		log "编译Java完成，准备开始测试！"
	else
		log "编译Java失败，写入负值测试结果！"
		tests_num=-2
		errors_num=-2
		failures_num=-2
		skipped_num=-2
		successRate=-2
		insert_sql_java="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'JAVA')"
		mysql_exec "${insert_sql_java}"
		return 1
	fi
	log "开始测试Java接口"
	start_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	start_test=$(nohup mvn -Dtsfile.version="${tsfile_ver}" surefire-report:report > /dev/null 2>&1 &)
	for (( t_wait = 0; t_wait <= 20; ))
	do
		cd "${TEST_JAVA_TOOL_PATH}" || return 1
		result_file=${TEST_JAVA_TOOL_PATH}/target/site/surefire-report.html
		if [ ! -f "$result_file" ]; then
			now_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
			t_time=$(($(date +%s -d "${now_time}") - $(date +%s -d "${start_time}")))
			if [ $t_time -ge 14400 ]; then
				log "Java测试失败"
				flag=1
				break
			fi
			continue
		else
			log "Java测试完成"
			break
		fi
	done
	end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	# 防止测试报告文档内容还未生成完全，导致脚本获取空值
	sleep 60
	if [ $flag -eq 0 ]; then
		#收集测试结果
		cd "${TEST_JAVA_TOOL_PATH}" || return 1
		# 从HTML报告中提取Java测试结果
		tests_num=$(grep -o '<td align="left">[0-9]*</td>' ${TEST_JAVA_TOOL_PATH}/target/site/surefire-report.html | sed -n '1p' | grep -o '[0-9]*')
		errors_num=$(grep -o '<td align="left">[0-9]*</td>' ${TEST_JAVA_TOOL_PATH}/target/site/surefire-report.html | sed -n '2p' | grep -o '[0-9]*')
		failures_num=$(grep -o '<td align="left">[0-9]*</td>' ${TEST_JAVA_TOOL_PATH}/target/site/surefire-report.html | sed -n '3p' | grep -o '[0-9]*')
		skipped_num=$(grep -o '<td align="left">[0-9]*</td>' ${TEST_JAVA_TOOL_PATH}/target/site/surefire-report.html | sed -n '4p' | grep -o '[0-9]*')
		successRate=$(grep -o '<td align="left">[0-9]*%</td>' ${TEST_JAVA_TOOL_PATH}/target/site/surefire-report.html | sed -n '1p' | grep -o '[0-9]*%')
		successRate=${successRate//%/}
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_java="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'JAVA')"
		mysql_exec "${insert_sql_java}"
		if [ $? -ne 0 ]; then
			log "执行mysql命令失败"
			#收集测试结果
			tests_num=-4
			errors_num=-4
			failures_num=-4
			skipped_num=-4
			successRate=-4
			#结果写入mysql
			cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
			sql=$(cat <<EOF
			insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark,insert_sql) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'JAVA',"${insert_sql_java}")
EOF
			)
			mysql_exec "$sql"
			log "备份Java测试报告"
			backup_api_failure java "${last_cid_TsFile}" "${failures_num}" "${TEST_JAVA_TOOL_PATH}/target/site"
			return 1
		fi
	else
		#收集测试结果
		cd "${TEST_JAVA_TOOL_PATH}" || return 1
		tests_num=-3
		errors_num=-3
		failures_num=-3
		skipped_num=-3
		successRate=-3
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_java="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'JAVA')"
		mysql_exec "${insert_sql_java}"
	fi
	#备份本次测试
	log "备份Java测试报告"
	rm -rf -- "${BK_PATH:?}/java/"*
	cp -rf ${TEST_JAVA_TOOL_PATH}/target/site ${BK_PATH}/java
#	cd ${BK_PATH}/java
#	git add .
#	git commit -m ${last_cid_TsFile}_${failures_num}
#	git push -f
}
# 功能：执行指定语言、接口或测试场景
test_cpp_tsfile_api_test() {
	# C++代码编译
	log "编译C++"
	cd "${TSFILE_PATH}" || return 1
	comp_cpp=$(timeout 7200s  bash -c "mvn clean install -P with-cpp -DskipTests ${TSFILE_DEPS_OPTS}")
	if [ $? -eq 0 ]; then
		log "编译C++完成，准备开始测试！"
	else
		log "编译C++失败，写入负值测试结果！"
		tests_num=-2
		errors_num=-2
		failures_num=-2
		skipped_num=-2
		successRate=-2
		insert_sql_cpp="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'CPP')"
		mysql_exec "${insert_sql_cpp}"
		return 1
	fi
	# 拷贝Cpp工具到测试路径
	if [ ! -d "${TEST_CPP_TOOL_PATH}" ]; then
		mkdir -p ${TEST_CPP_TOOL_PATH}
	else
		rm -rf -- "${TEST_CPP_TOOL_PATH}"
		mkdir -p ${TEST_CPP_TOOL_PATH}
	fi
	cp -rf ${CPP_TOOL_PATH}/* ${TEST_CPP_TOOL_PATH}/
	# 拷贝依赖到工具中
	cp -rf ${TSFILE_PATH}/cpp/target/build/include/* ${TEST_CPP_TOOL_PATH}/include/
	cp -rf ${TSFILE_PATH}/cpp/third_party/antlr4-cpp-runtime-4/runtime/src/* ${TEST_CPP_TOOL_PATH}/include/
	cp -rf ${TSFILE_PATH}/cpp/target/build/lib/* ${TEST_CPP_TOOL_PATH}/lib/
	# 产品构建的依赖库使用 tsfile_*_bundled 命名，测试工具链按标准库名查找，建立同名软链
	ln -sf libtsfile_antlr4_bundled.a ${TEST_CPP_TOOL_PATH}/lib/libantlr4-runtime.a
	ln -sf libtsfile_antlr4_bundled.a ${TEST_CPP_TOOL_PATH}/lib/libantlr4-runtime.so
	ln -sf libtsfile_lzokay_bundled.a ${TEST_CPP_TOOL_PATH}/lib/liblzokay.a
	ln -sf libtsfile_lz4_bundled.a ${TEST_CPP_TOOL_PATH}/lib/libLZ4.a
	# 测试仓库自带的 bin/tsfile-cli 为旧版预编译产物（依赖 libtsfile.so.2.4.1.dev），改用当前产品构建的 CLI
	if [ -x "${TSFILE_PATH}/cpp/target/build/bin/tsfile-cli" ]; then
		cp -f "${TSFILE_PATH}/cpp/target/build/bin/tsfile-cli" "${TEST_CPP_TOOL_PATH}/bin/tsfile-cli"
		chmod +x "${TEST_CPP_TOOL_PATH}/bin/tsfile-cli"
	else
		log "警告：未找到产品构建的 tsfile-cli，CLI 用例可能失败"
	fi
	# 编译工具
	cd "${TEST_CPP_TOOL_PATH}" || return 1
	compile=$(timeout 300s bash -c "source /etc/profile && ./compile.sh")
	if [ $? -eq 0 ]; then
		log "编译Cpp测试工具完成，准备开始测试！"
	else
		log "编译Cpp工具失败，写入负值测试结果！"
		tests_num=-3
		errors_num=-3
		failures_num=-3
		skipped_num=-3
		successRate=-3
		insert_sql_cpp="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'CPP')"
		mysql_exec "${insert_sql_cpp}"
		return 1
	fi
	log "开始Cpp测试"
	start_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	# 跨语言 fixture 用例依赖显式路径（默认值为相对路径或开发机路径）
	export TSFILE168_ALP_FIXTURE="${TEST_CPP_TOOL_PATH}/fixtures/tsfile168/alp_python_written.tsfile"
	export TSFILE168_JAVA_FIXTURE="${TEST_CPP_TOOL_PATH}/build/test/tsfile168_alp_java_compat.tsfile"
	start_test=$(timeout 7200s bash -c "source /etc/profile && ./run.sh")
	for (( t_wait = 0; t_wait <= 20; ))
	do
		cd "${TEST_CPP_TOOL_PATH}" || return 1
		result_file=${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json
		if [ ! -f "$result_file" ]; then
			now_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
			t_time=$(($(date +%s -d "${now_time}") - $(date +%s -d "${start_time}")))
			if [ $t_time -ge 14400 ]; then
				log "Cpp测试失败"
				flag=1
				break
			fi
			continue
		else
			log "Cpp测试完成"
			break
		fi
	done
	end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	# 防止测试报告文档内容还未生成完全，导致脚本获取空值
	sleep 60
	if [ $flag -eq 0 ]; then
		#收集测试结果
		cd "${TEST_CPP_TOOL_PATH}" || return 1
		tests_num=$(jq -r '.tests' "${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json")
		errors_num=$(jq -r '.errors' "${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json")
		failures_num=$(jq -r '.failures' "${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json")
		skipped_num=$(jq -r '.disabled' "${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json")
		successRate=$(awk -v t="$tests_num" -v e="$errors_num" -v f="$failures_num" -v s="$skipped_num" 'BEGIN{printf "%.2f", t?((t-e-f-s)*100/t):0}')
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_cpp="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'CPP')"
		mysql_exec "${insert_sql_cpp}"
		if [ $? -ne 0 ]; then
			log "执行mysql命令失败"
			#收集测试结果
			tests_num=-5
			errors_num=-5
			failures_num=-5
			skipped_num=-5
			successRate=-5
			#结果写入mysql
			cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
			sql=$(cat <<EOF
			insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark,insert_sql) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'CPP',"${insert_sql_cpp}")
EOF
			)
			mysql_exec "$sql"
			log "备份Cpp测试报告"
			backup_api_failure cpp "${last_cid_TsFile}" "${failures_num}" "${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json"
			return 1
		fi
	else
		#收集测试结果
		cd "${TEST_CPP_TOOL_PATH}" || return 1
		tests_num=-4
		errors_num=-4
		failures_num=-4
		skipped_num=-4
		successRate=-4
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_cpp="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'CPP')"
		mysql_exec "${insert_sql_cpp}"
	fi
	#备份本次测试
	log "备份Cpp测试报告"
	rm -rf -- "${BK_PATH:?}/cpp/"*
	cp -f ${TEST_CPP_TOOL_PATH}/build/test/cpp_tsfile_test_report.json ${BK_PATH}/cpp/
#	cd ${BK_PATH}/cpp
#	git add .
#	git commit -m ${last_cid_TsFile}_${failures_num}
#	git push -f
}
# 功能：执行指定语言、接口或测试场景
test_go_tsfile_api_test() { # 测试Go
	# 拷贝Go工具到测试路径
	if [ ! -d "${TEST_GO_TOOL_PATH}" ]; then
		mkdir -p ${TEST_GO_TOOL_PATH}
	else
		rm -rf -- "${TEST_GO_TOOL_PATH}"
		mkdir -p ${TEST_GO_TOOL_PATH}
	fi
	cp -rf ${GO_TOOL_PATH}/* ${TEST_GO_TOOL_PATH}/
	# 清理历史产物，避免读到陈旧 build/reports
	rm -rf -- "${TEST_GO_TOOL_PATH}/build" "${TEST_GO_TOOL_PATH}/reports"
	# 编译工具（go build + go test -c；cgo 编译期链接 ${TSFILE_PATH}/cpp/target/build 产物）
	cd "${TEST_GO_TOOL_PATH}" || return 1
	export GO_BIN="${GO_BIN:-/data/iotdb-test/tools/go/go1.22.12/bin/go}"
	export GOPATH="${GOPATH:-/data/iotdb-test/tools/go/gopath}"
	export GOCACHE="${GOCACHE:-/data/iotdb-test/tools/go/gocache}"
	export GOPROXY="${GOPROXY:-https://mirrors.aliyun.com/goproxy,https://goproxy.cn,direct}"
	export GOSUMDB="${GOSUMDB:-sum.golang.google.cn}"
	export GOTOOLCHAIN="${GOTOOLCHAIN:-local}"
	# 上游 go 工具 start.sh 已移除 prepare（改由 PLM 产品源码构建）；场景自行编译测试二进制
	compile=$(timeout 3600s bash -c '
		set -e
		"$GO_BIN" build ./...
		mkdir -p build
		"$GO_BIN" test -c -o build/tsuite.test ./tsuite
	')
	if [ $? -eq 0 ]
	then
		log "编译Go完成，准备开始测试！"
	else
		log "编译Go失败，写入负值测试结果！"
		tests_num=-2
		errors_num=-2
		failures_num=-2
		skipped_num=-2
		successRate=-2
		insert_sql_go="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'GO')"
		mysql_exec "${insert_sql_go}"
		return 1
	fi
	log "开始测试Go接口"
	start_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	start_test=$(timeout 7200s bash -c "sh start.sh all")
	for (( t_wait = 0; t_wait <= 20; ))
	do
		cd "${TEST_GO_TOOL_PATH}" || return 1
		result_file=${TEST_GO_TOOL_PATH}/reports/all.xml
		if [ ! -f "$result_file" ]; then
			now_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
			t_time=$(($(date +%s -d "${now_time}") - $(date +%s -d "${start_time}")))
			if [ $t_time -ge 14400 ]; then
				log "Go测试失败"
				flag=1
				break
			fi
			sleep 10
			continue
		else
			log "Go测试完成"
			break
		fi
	done
	end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	# 防止测试报告文档内容还未生成完全，导致脚本获取空值
	sleep 60
	if [ $flag -eq 0 ]; then
		#收集测试结果
		cd "${TEST_GO_TOOL_PATH}" || return 1
		# 从JUnit XML报告中提取Go测试结果（go test 无独立 error 分类，errors 恒为 0）
		suite_line=$(grep -o '<testsuite [^>]*>' ${TEST_GO_TOOL_PATH}/reports/all.xml | head -1)
		tests_num=$(printf '%s' "$suite_line" | grep -o 'tests="[0-9]*"' | grep -o '[0-9]*')
		failures_num=$(printf '%s' "$suite_line" | grep -o 'failures="[0-9]*"' | grep -o '[0-9]*')
		skipped_num=$(printf '%s' "$suite_line" | grep -o 'skipped="[0-9]*"' | grep -o '[0-9]*')
		errors_num=0
		successRate=$(awk -v t="$tests_num" -v e="$errors_num" -v f="$failures_num" -v s="$skipped_num" 'BEGIN{printf "%.2f", t?((t-e-f-s)*100/t):0}')
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_go="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'GO')"
		mysql_exec "${insert_sql_go}"
		if [ $? -ne 0 ]; then
			log "执行mysql命令失败"
			#收集测试结果
			tests_num=-5
			errors_num=-5
			failures_num=-5
			skipped_num=-5
			successRate=-5
			#结果写入mysql
			cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
			sql=$(cat <<EOF
			insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark,insert_sql) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'GO',"${insert_sql_go}")
EOF
			)
			mysql_exec "$sql"
			log "备份Go测试报告"
			backup_api_failure go "${last_cid_TsFile}" "${failures_num}" "${TEST_GO_TOOL_PATH}/reports"
			return 1
		fi
	else
		#收集测试结果
		cd "${TEST_GO_TOOL_PATH}" || return 1
		tests_num=-4
		errors_num=-4
		failures_num=-4
		skipped_num=-4
		successRate=-4
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_go="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'GO')"
		mysql_exec "${insert_sql_go}"
	fi
	#备份本次测试
	log "备份Go测试报告"
	mkdir -p "${BK_PATH}/go"
	rm -rf -- "${BK_PATH:?}/go/"*
	cp -rf ${TEST_GO_TOOL_PATH}/reports/* ${BK_PATH}/go
}
# 功能：执行指定语言、接口或测试场景
test_python_tsfile_api_test() { # 测试Python
	# Python代码编译
	log "编译python"
	cd "${TSFILE_PATH}" || return 1
	comp_python=$(timeout 7200s  bash -c "mvn clean install -P with-python -DskipTests ${TSFILE_DEPS_OPTS}")
	if [ $? -eq 0 ]; then
		log "编译Python完成，准备开始测试！"
	else
		log "编译Python失败，写入负值测试结果！"
		tests_num=-2
		errors_num=-2
		failures_num=-2
		skipped_num=-2
		successRate=-2
		insert_sql_python="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'PYTHON')"
		mysql_exec "${insert_sql_python}"
		return 1
	fi
	# 拷贝Python工具到测试路径
	if [ ! -d "${TEST_PYTHON_TOOL_PATH}" ]; then
		mkdir -p ${TEST_PYTHON_TOOL_PATH}
	else
		rm -rf -- "${TEST_PYTHON_TOOL_PATH}"
		mkdir -p ${TEST_PYTHON_TOOL_PATH}
	fi
	cp -rf ${PYTHON_TOOL_PATH}/* ${TEST_PYTHON_TOOL_PATH}/
	# 创建测试环境，安装测试依赖
	cd "${TEST_PYTHON_TOOL_PATH}" || return 1
	python3 -m venv venv
	source venv/bin/activate
	pip3 install pytest
	pip3 install pyyaml
	pip3 install pytest-html
	pip3 install numpy
	pip3 install pandas
	pip3 install pyarrow
	pip3 install ${TSFILE_PATH}/python/dist/tsfile-*.whl
 # 引入TsFile依赖
	if [ $? -eq 1 ]; then
		log "引入TsFile依赖失败"
		tests_num=-3
		errors_num=-3
		failures_num=-3
		skipped_num=-3
		successRate=-3
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_python="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'PYTHON')"
		mysql_exec "${insert_sql_python}"
		deactivate
		return 1
	fi
	# 开始测试
	log "Python开始测试"
	# pytest 访问本地故障注入 HTTP 服务（127.0.0.1），需绕过全局 HTTP(S)_PROXY，否则 urllib 经代理返回 502
	export no_proxy="127.0.0.1,localhost"
	export NO_PROXY="${no_proxy}"
	cd ${TEST_PYTHON_TOOL_PATH}/tests
	start_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	start_test=$(timeout 7200s bash -c "pytest --html=../reports/report.html")
	for (( t_wait = 0; t_wait <= 20; ))
	do
		cd "${TEST_PYTHON_TOOL_PATH}" || return 1
		result_file=${TEST_PYTHON_TOOL_PATH}/reports/report.html
		if [ ! -f "$result_file" ]; then
			now_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
			t_time=$(($(date +%s -d "${now_time}") - $(date +%s -d "${start_time}")))
			if [ $t_time -ge 14400 ]; then
				log "Python测试失败"
				flag=1
				break
			fi
			continue
		else
			log "Python测试完成"
			break
		fi
	done
	end_time=$(date -d today +"%Y-%m-%d %H:%M:%S")
	# 防止测试报告文档内容还未生成完全，导致脚本获取空值
	sleep 60
	deactivate
	if [ $flag -eq 0 ]; then
		#收集测试结果
		cd "${TEST_PYTHON_TOOL_PATH}" || return 1
		# 从HTML报告中提取测试结果
		tests_num=$(grep -o '[0-9]\+ tests' ${TEST_PYTHON_TOOL_PATH}/reports/report.html | head -1 | grep -o '[0-9]\+')
		errors_num=$(grep -o '[0-9]\+ Error' ${TEST_PYTHON_TOOL_PATH}/reports/report.html | head -1 | grep -o '[0-9]\+')
		failures_num=$(grep -o '[0-9]\+ Failed' ${TEST_PYTHON_TOOL_PATH}/reports/report.html | head -1 | grep -o '[0-9]\+')
		skipped_num=$(grep -o '[0-9]\+ Skipped' ${TEST_PYTHON_TOOL_PATH}/reports/report.html | head -1 | grep -o '[0-9]\+')
		passed_num=$(grep -o '[0-9]\+ Passed' ${TEST_PYTHON_TOOL_PATH}/reports/report.html | head -1 | grep -o '[0-9]\+')
		successRate=$(awk -v t="$tests_num" -v e="$errors_num" -v f="$failures_num" -v s="$skipped_num" 'BEGIN{printf "%.2f", t?((t-e-f-s)*100/t):0}')
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_python="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'PYTHON')"
		mysql_exec "${insert_sql_python}"
		if [ $? -ne 0 ]; then
			log "执行mysql命令失败"
			#收集测试结果
			tests_num=-5
			errors_num=-5
			failures_num=-5
			skipped_num=-5
			successRate=-5
			#结果写入mysql
			cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
			sql=$(cat <<EOF
			insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark,insert_sql) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'PYTHON',"${insert_sql_python}")
EOF
			)
			mysql_exec "$sql"
			log "备份Python测试报告"
			backup_api_failure python "${last_cid_TsFile}" "${failures_num}" "${TEST_PYTHON_TOOL_PATH}/reports"
			return 1
		fi
	else
		#收集测试结果
		cd "${TEST_PYTHON_TOOL_PATH}" || return 1
		tests_num=-4
		errors_num=-4
		failures_num=-4
		skipped_num=-4
		successRate=-4
		#结果写入mysql
		cost_time=$(($(date +%s -d "${end_time}") - $(date +%s -d "${start_time}")))
		insert_sql_python="insert into ${TABLENAME} (test_date_time,commit_id,tests_num,errors_num,failures_num,skipped_num,successRate,start_time,end_time,cost_time,remark) values(${test_date_time},'${commit_id_TsFile}',${tests_num},${errors_num},${failures_num},${skipped_num},${successRate},'${start_time}','${end_time}',${cost_time},'PYTHON')"
		mysql_exec "${insert_sql_python}"
	fi
	#备份本次测试
	log "备份Python测试报告"
	rm -rf -- "${BK_PATH:?}/python/"*
	cp -rf ${TEST_PYTHON_TOOL_PATH}/reports/* ${BK_PATH}/python
#	cd ${BK_PATH}/python
#	git add .
#	git commit -m ${last_cid_TsFile}_${failures_num}
#	git push -f
}
# 功能：校验运行环境并编排当前脚本的完整测试流程
main() {
ensure_runtime_dependencies
check_password
printf 'ontesting\n' > "${INIT_PATH}/test_type_file"
# 初始化参数
init_items
# 收集TsFile当前和最新的commit，拉取最新的代码
cd "${TSFILE_PATH}" || return 1
last_cid_TsFile=$(git_current_commit "${TSFILE_PATH}")
git_sync_branch "${TSFILE_PATH}" develop 100
commit_id_TsFile=$(git_current_commit "${TSFILE_PATH}")
# 获取TsFile的commit信息时间
test_date_time=$(date -d @$(git show -s --format=%ct HEAD) +%Y%m%d%H%M%S)
# 更新测试工具
cd "${JAVA_TOOL_PATH}" || return 1
git_pull_repository "${JAVA_TOOL_PATH}" 100
cd "${CPP_TOOL_PATH}" || return 1
git_pull_repository "${CPP_TOOL_PATH}" 100
cd "${PYTHON_TOOL_PATH}" || return 1
git_pull_repository "${PYTHON_TOOL_PATH}" 100
cd "${GO_TOOL_PATH}" || return 1
git_pull_repository "${GO_TOOL_PATH}" 100
# 对比判定是否启动测试
if [ "${last_cid_TsFile}" != "${commit_id_TsFile}" ]; then
	# 跨语言 CLI 互通用例统一使用本轮产品构建的 CLI（Cpp 段构建后拷贝到测试目录）
	export TSFILE_CLI="${TSFILE_CLI:-${TEST_CPP_TOOL_PATH}/bin/tsfile-cli}"
	run_api_test_suite \
		"Cpp:test_cpp_tsfile_api_test" \
		"Go:test_go_tsfile_api_test" \
		"Java:test_java_tsfile_api_test" \
		"Python:test_python_tsfile_api_test" || true
	###############################测试完成###############################
	log "本轮测试${test_date_time}已结束."
	sleep 300s
else
	log "没有更新，都执行过测试"
	sleep 300s
fi
printf 'native_api_test\n' > "${INIT_PATH}/test_type_file"
}

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../common/runtime_common.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../common/api_test_common.sh"

main "$@"
