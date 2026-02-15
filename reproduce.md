# Spring4Shell (CVE-2022-22965) 漏洞完整复现说明

本文档面向无安全/Spring 背景的读者，从漏洞是什么、为什么能利用、到如何在本仓库（mall 项目）中一步步复现，均做详细说明。

---

## 一、漏洞简介

- **CVE 编号**：CVE-2022-22965  
- **俗称**：Spring4Shell（与 2017 年 Struts2 的 “Struts2 漏洞” 命名方式类似，指 Spring Framework 的 RCE）  
- **披露时间**：2022 年 3 月底  
- **危害**：在满足一定条件下，攻击者可通过 HTTP 请求远程执行任意命令（RCE），进而完全控制服务器。  
- **根本原因**：Spring Framework 在 JDK 9+ 上对请求参数做数据绑定时，未限制“可绑定的属性路径”，导致攻击者能通过形如 `class.module.classLoader...` 的参数名，改写 Tomcat 内部对象（如 AccessLogValve）的配置，从而把恶意 JSP 写入磁盘并执行，实现 RCE。

---

## 二、必要背景知识（帮助理解“完整链路”）

阅读本节后，可以更好理解第三节的“漏洞完整链路”。

### 2.1 Spring MVC 的数据绑定

- Spring MVC 处理 HTTP 请求时，可以把请求参数自动绑定到 Java 对象的属性上。  
- 例如：请求参数 `name=Alice` 会调用 POJO 的 `setName("Alice")`。  
- 若参数名为 `user.address.city`，框架会沿 `user → address → city` 一路调用 getter/setter，即**嵌套属性绑定**。  
- 漏洞点：框架没有禁止对“敏感路径”的绑定。攻击者可以构造 `class.module.classLoader.resources.context...` 这样的参数名，从当前 Controller 的 POJO 的 `class` 开始，一路访问到 Tomcat 的 `ClassLoader`、`Context` 等内部对象，并修改其属性。

### 2.2 JDK 9 的 `Class.getModule()`

- JDK 9 引入模块系统后，`Class` 多了一个 `getModule()` 方法，返回 `java.lang.Module`。  
- 从任意 POJO 的 `getClass()` 出发，可以链式调用：  
  `getClass().getModule().getClassLoader()`  
  从而拿到当前 Web 应用的 **ClassLoader**（Tomcat 下通常是 `WebappClassLoader`）。  
- 因此，**只有在 JDK 9 及以上**，这条“从 POJO 到 ClassLoader”的链才存在；JDK 8 上无法通过 `class.module` 走到 ClassLoader，故不受此漏洞利用链影响。

### 2.3 Tomcat 的 WAR 部署与 AccessLogValve

- 应用以 **WAR** 形式部署到 Tomcat 时，由 Tomcat 加载 WAR、创建 Context 和 ClassLoader。  
- 每个 Web 应用对应一个 `StandardContext`，其父容器是 Host；Host 的 Pipeline 里有一个 **AccessLogValve**，负责把访问日志写到文件。  
- AccessLogValve 可通过以下属性控制“写什么、写到哪里”：  
  - `pattern`：日志每行的格式（可包含 JSP 代码）；  
  - `suffix`：文件后缀（可设为 `.jsp`）；  
  - `directory`：写入目录（可设为 `webapps/ROOT`）；  
  - `prefix`：文件名前缀；  
  - `fileDateFormat`：文件名中的日期格式（可设为空，使文件名固定）。  
- 若攻击者能通过 Spring 的数据绑定，把上述属性改成恶意值，那么**下一次有请求进来时**，Tomcat 在写访问日志时就会把“日志内容”写成 JSP 文件到 `webapps/ROOT/`，从而被当作 JSP 执行，实现 RCE。

### 2.4 为何“可执行 JAR + 内嵌 Tomcat”通常不受影响

- Spring Boot 默认打的是**可执行 JAR**，内嵌 Tomcat，应用由 Spring Boot 自己启动，**不是**由外部 Tomcat 加载 WAR。  
- 此时没有“Tomcat 的 StandardContext + AccessLogValve”这条链，攻击者无法通过数据绑定改写 AccessLogValve，因此常见 Spring Boot JAR 部署方式下，此漏洞**无法按“写 JSP 到 ROOT”的方式**利用。  
- 本复现为了满足“WAR + 外部 Tomcat”的条件，刻意把 mall-admin 改成 WAR 并部署到独立 Tomcat。

---

## 三、漏洞完整利用链路（从一次请求到 RCE）

下面用“一次恶意 POST 请求”的视角，把从发起到拿到 RCE 的整条链路说清楚。

1. **攻击者发送恶意 POST 请求**  
   - 目标：一个会把请求参数绑定到 POJO 的接口（例如本复现里的 `POST /mall-admin/greeting`，使用 `@ModelAttribute Greeting greeting`）。  
   - 请求体为 `application/x-www-form-urlencoded`，参数名形如：  
     - `class.module.classLoader.resources.context.parent.pipeline.first.pattern=...`  
     - `class.module.classLoader.resources.context.parent.pipeline.first.suffix=.jsp`  
     - `class.module.classLoader.resources.context.parent.pipeline.first.directory=webapps/ROOT`  
     - `class.module.classLoader.resources.context.parent.pipeline.first.prefix=tomcatwar`  
     - `class.module.classLoader.resources.context.parent.pipeline.first.fileDateFormat=`  
   - 这些名字对应 Spring 的**嵌套属性绑定**路径。

2. **Spring MVC 解析参数并做数据绑定**  
   - 对 `Greeting` 类型的 `greeting` 参数，Spring 会处理所有以“可绑定”路径为名的参数。  
   - `class`：对应 `greeting.getClass()`（当前 POJO 的 Class 对象）。  
   - `class.module`：JDK 9+ 上为 `getClass().getModule()`。  
   - `class.module.classLoader`：当前 Web 应用的 `WebappClassLoader`。  
   - `class.module.classLoader.resources`：Tomcat 的 `StandardRoot`（资源根）。  
   - `class.module.classLoader.resources.context`：当前应用的 `StandardContext`。  
   - `context.parent`：Host。  
   - `context.parent.pipeline.first`：Host 的 Pipeline 中第一个 Valve，即 **AccessLogValve**。  
   - 于是，上述参数会变成对 AccessLogValve 的 `pattern`、`suffix`、`directory`、`prefix`、`fileDateFormat` 的 setter 调用，**在内存中修改了 Tomcat 的日志配置**。

3. **pattern 被设为“恶意 JSP 代码”**  
   - POC 里 `pattern` 的值（解码后）实际是一段 JSP：  
     - 当请求带有 `pwd=j` 时，从 `request.getParameter("cmd")` 取命令，用 `Runtime.getRuntime().exec()` 执行，并把输出通过 `out.println` 打回页面。  
   - `suffix` 设为 `.jsp`，`directory` 设为 `webapps/ROOT`，`prefix` 设为 `tomcatwar`，`fileDateFormat` 设为空，这样**下一次写日志时**，会向 `webapps/ROOT/tomcatwar.jsp` 写入内容，且该内容就是这段 JSP。

4. **触发“写日志”并生成 JSP 文件**  
   - 恶意请求处理完后，Tomcat 会照常处理后续请求。  
   - 对**后续任意请求**，AccessLogValve 会按当前（已被篡改的）`pattern`/`suffix`/`directory`/`prefix` 写“访问日志”。  
   - 此时写入的“日志文件”实际是 `webapps/ROOT/tomcatwar.jsp`，内容为 JSP 代码。

5. **访问 JSP，执行任意命令（RCE）**  
   - 攻击者访问：  
     `http://目标:端口/tomcatwar.jsp?pwd=j&cmd=whoami`  
   - Tomcat 将 `tomcatwar.jsp` 当作 JSP 编译并执行，执行 `Runtime.getRuntime().exec("whoami")` 并把结果输出到响应，完成 RCE。

**小结**：  
- 漏洞本质 = **数据绑定未限制可访问路径** + **JDK 9+ 的 class → module → classLoader** + **Tomcat WAR 部署下 AccessLogValve 可被改写**。  
- 利用链：**恶意 POST 改写 AccessLogValve 配置 → 后续请求触发写“日志” → 日志实为 JSP 写入 webapps/ROOT → 访问该 JSP 执行命令**。

---

## 四、受影响条件（必须同时满足）

| 条件 | 说明 |
|------|------|
| Spring Framework 版本 | 5.2.0 ≤ 版本 < 5.2.20，或 5.3.0 ≤ 版本 < 5.3.18（本仓库使用 Spring Boot 2.3.0，内嵌 Spring 5.2.x，在受影响范围内） |
| JDK 版本 | 必须 JDK 9 及以上（否则没有 `class.module.classLoader` 链） |
| 部署方式 | 应用以 **WAR** 部署到 **Apache Tomcat**（内嵌 Tomcat 的 JAR 部署不满足“改写 AccessLogValve”的利用链） |
| Tomcat 版本 | 需为**未打 CVE 缓解**的版本（Tomcat 9.0.62 之前、10.0.20 之前等；本复现使用 9.0.60） |
| 接口类型 | 存在可将请求参数绑定到 POJO 的接口（如 `@ModelAttribute`、表单绑定等），且该接口可被未认证或已认证用户访问 |

---

## 五、本仓库复现环境说明

- **项目**：mall（电商后台管理系统），Git 仓库中已包含 Spring4Shell 复现脚本与配置。  
- **为何用 mall**：  
  - 使用 Spring Boot 2.3.0（Spring Framework 5.2.x），满足漏洞版本；  
  - 通过“打补丁”改为 WAR 并增加一个简单的 `/greeting` 接口，满足“可绑定 POJO 的接口”；  
  - 本机用 Docker 起 MySQL、Redis、Tomcat，环境隔离、易于复现与清理。  
- **复现目录**：`spring4shell_mall_reproduce/`，包含：  
  - `apply_patch.sh`：把 mall-admin 改为 WAR、增加 GreetingController；  
  - `docker-compose.yml`：MySQL、Redis、Tomcat（固定使用 Tomcat 9.0.60）；  
  - `run.sh`：一键起库、导库、起 Tomcat、跑 POC；  
  - `poc.py`：发送恶意 POST 并检测是否写入 webshell。

---

## 六、复现前准备（环境与依赖）

### 6.1 本机需要安装

- **Git**：用于切换 mall 到指定提交。  
- **Docker、Docker Compose**：用于运行 MySQL、Redis、Tomcat。  
- **JDK 11**：用于编译 mall（本复现使用 JDK 11 构建；运行由 Tomcat 容器内 JDK 11 负责）。  
- **Maven**：用于执行 `mvn package` 打 WAR。  
- **Python 3** 及 **requests**：用于运行 `poc.py`。

### 6.2 本仓库已做的修改（避免你踩坑）

为让 `mall.sql` 能顺利导入、应用能正常启动、POC 能访问到绑定接口，仓库内已包含以下修改（了解即可，不必再改）：

1. **数据库脚本**（`document/sql/mall.sql`）  
   - 部分表字段长度过小，在 UTF-8 下会导致 “Data too long” 错误。已对以下字段做扩大处理（仅做复现用）：  
     - `pms_product.name`：`varchar(64)` → `varchar(255)`  
     - `sms_home_new_product.product_name`、`sms_home_recommend_product.product_name`：`varchar(64)` → `varchar(255)`  
   - 若你使用未改过的官方 mall.sql，需自行按需放大上述字段，否则导入会报错。

2. **安全白名单**（`mall-admin/src/main/resources/application.yml`）  
   - mall-admin 默认所有接口需登录。已在 `secure.ignored.urls` 中增加 `/greeting`，使 POC 能**未认证**访问 `POST /mall-admin/greeting`。  
   - 若不开放 `/greeting`，POC 会得到 401，无法完成数据绑定，无法复现。

3. **Tomcat 镜像版本**（`spring4shell_mall_reproduce/docker-compose.yml`）  
   - 必须使用**未打 CVE 缓解**的 Tomcat。已固定为 `tomcat:9.0.60-jdk11`。  
   - 若使用 `tomcat:9-jdk11`（最新 9.x），可能是 9.0.62+，已缓解，利用会失败。

---

## 七、详细复现步骤

以下在 **mall 项目根目录**（即包含 `pom.xml`、`document/`、`spring4shell_mall_reproduce/` 的目录）执行。路径以 `/scr/hongwei/projects/adk-python/mall` 为例，你可替换为自己的 mall 路径。

### 步骤 1：进入项目并检出受影响版本

```bash
cd /scr/hongwei/projects/adk-python/mall
git checkout b925885~1
```

- `b925885~1` 表示当前使用的 mall 提交的“上一版”，保证使用未修复的依赖与代码结构。  
- 若你本地没有该提交，可用 `git fetch` 或从上游拉取后再执行。

### 步骤 2：应用 Spring4Shell 复现补丁

```bash
./spring4shell_mall_reproduce/apply_patch.sh
```

该脚本会：

- 将 **mall-admin** 的打包方式从 `jar` 改为 **war**；  
- 在 `pom.xml` 中为 `spring-boot-starter-tomcat` 增加 `<scope>provided</scope>`（由外部 Tomcat 提供）；  
- 让 `MallAdminApplication` 继承 `SpringBootServletInitializer`，使 WAR 可被 Tomcat 正确启动；  
- 新增 `Greeting` DTO 与 `GreetingController`，提供 `GET/POST /greeting`，其中 POST 使用 `@ModelAttribute Greeting greeting`，供 POC 绑定恶意参数。

执行后终端会提示：`Patch applied. Run: mvn clean package -pl mall-admin -am -DskipTests`。

### 步骤 3：使用 JDK 11 编译并打 WAR

```bash
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
mvn clean package -pl mall-admin -am -DskipTests
```

- 若系统没有 `java-11-openjdk-amd64`，请改为你本机 JDK 11 的安装路径（如 macOS 上常见为 `/Library/Java/JavaVirtualMachines/...`）。  
- 成功后，会在 `mall-admin/target/` 下生成 **mall-admin-1.0-SNAPSHOT.war**。

### 步骤 4：一键启动环境并运行 POC（推荐）

```bash
./spring4shell_mall_reproduce/run.sh
```

该脚本会依次：

1. 使用 `docker-compose` 启动 **MySQL**、**Redis**；  
2. 等待约 20 秒后，向 MySQL 导入 **document/sql/mall.sql**（创建库 `mall` 并建表、导入数据）；  
3. 启动 **Tomcat** 容器，并将 `mall-admin/target/mall-admin-1.0-SNAPSHOT.war` 挂载到容器内 `webapps/mall-admin.war`；  
4. 等待约 90 秒（等待 Tomcat 解压并部署 WAR）；  
5. 调用 **poc.py**，向 `http://localhost:9090/mall-admin/greeting` 发送恶意 POST；  
6. 在终端打印是否检测到 webshell（`[+] Vulnerable!` 或 `[-] Not vulnerable`）。

若一切正常，你会看到类似：

```text
[+] Vulnerable! Webshell: http://localhost:9090/tomcatwar.jsp?pwd=j&cmd=whoami
```

### 步骤 5（可选）：完全手动执行

若希望分步执行或排查问题，可不用 `run.sh`，按下面来：

```bash
# 4.1 仅启动 MySQL、Redis
cd /scr/hongwei/projects/adk-python/mall/spring4shell_mall_reproduce
docker-compose up -d mysql redis

# 4.2 等待 MySQL 就绪后导入数据库（约 20 秒）
sleep 20
docker exec -i spring4shell-mysql mysql -uroot -proot -e "DROP DATABASE IF EXISTS mall; CREATE DATABASE mall;"
docker exec -i spring4shell-mysql mysql -uroot -proot mall < ../document/sql/mall.sql

# 4.3 启动 Tomcat
docker-compose up -d tomcat

# 4.4 等待应用部署（约 90 秒）
sleep 90

# 4.5 运行 POC
python3 poc.py --url "http://localhost:9090/mall-admin/greeting"
```

### 步骤 6：验证 RCE（webshell）

POC 成功后，可用浏览器或 curl 访问 webshell，执行任意命令，例如：

```bash
curl "http://localhost:9090/tomcatwar.jsp?pwd=j&cmd=whoami"
```

若返回 `root`（或当前 Tomcat 进程用户），说明已取得该容器内的命令执行能力，RCE 复现成功。

可再试：

```bash
curl "http://localhost:9090/tomcatwar.jsp?pwd=j&cmd=id"
```

---

## 八、POC 在做什么（简要）

- **请求**：对 `POST /mall-admin/greeting` 发送一条 `application/x-www-form-urlencoded` 请求，请求体为多条以 `class.module.classLoader.resources.context.parent.pipeline.first.*` 开头的参数。  
- **作用**：通过 Spring 的数据绑定，把 Tomcat 的 AccessLogValve 的 `pattern` 改成一段 JSP（含 `Runtime.getRuntime().exec(cmd)`），并把 `suffix=.jsp`、`directory=webapps/ROOT`、`prefix=tomcatwar`、`fileDateFormat=` 等设好，使下一次写访问日志时在 `webapps/ROOT/tomcatwar.jsp` 写入该 JSP。  
- **检测**：约 10 秒后请求 `http://目标:9090/tomcatwar.jsp`，若返回 200，则判定存在漏洞并打印 webshell 地址；否则判定未利用成功。

---

## 九、修复与缓解建议（了解即可）

- **根本修复**：升级 Spring Framework 到 5.2.20+ 或 5.3.18+（或升级 Spring Boot 到包含上述 Spring 版本的发行版）。  
- **Tomcat 侧**：升级到已包含 CVE 缓解的版本（如 Tomcat 9.0.62+、10.0.20+ 等），可阻止此类利用。  
- **临时缓解**：若无法升级，可考虑降级到 JDK 8 运行（需业务兼容），或严格限制“可将请求参数绑定到任意 POJO 属性”的接口的访问范围。

---

## 十、清理环境

复现结束后，在 `spring4shell_mall_reproduce/` 目录下执行：

```bash
docker-compose down
```

会停止并删除 MySQL、Redis、Tomcat 容器及脚本中定义的 Docker 网络；数据卷（如 `mysql_data`）可根据需要再手动删除。

---

## 十一、参考资料

- [Spring 官方 CVE-2022-22965 说明](https://spring.io/security/cve-2022-22965)  
- [NVD CVE-2022-22965](https://nvd.nist.gov/vuln/detail/CVE-2022-22965)  
- 本仓库 `spring4shell_mall_reproduce/README.md`：简短复现步骤与原理摘要  

以上即为 Spring4Shell 的完整漏洞链路与在本仓库中的详细复现方法；若某一步报错，可先对照“复现前准备”和“受影响条件”检查环境与版本是否符合要求。
