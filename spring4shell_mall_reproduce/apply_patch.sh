#!/bin/bash
# Apply WAR packaging and GreetingController for Spring4Shell reproduction.
# Run from mall project root: ./spring4shell_mall_reproduce/apply_patch.sh

set -e
MALL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$MALL_ROOT"

# 1. Modify mall-admin/pom.xml
sed -i 's/<packaging>jar<\/packaging>/<packaging>war<\/packaging>/' mall-admin/pom.xml
if ! grep -q "spring-boot-starter-tomcat" mall-admin/pom.xml; then
  python3 << 'PY'
with open("mall-admin/pom.xml") as f:
    content = f.read()
dep = """        <dependency>
            <groupId>org.springframework.boot</groupId>
            <artifactId>spring-boot-starter-tomcat</artifactId>
            <scope>provided</scope>
        </dependency>
"""
content = content.replace("    </dependencies>", dep + "    </dependencies>")
with open("mall-admin/pom.xml", "w") as f:
    f.write(content)
PY
fi

# 2. Modify MallAdminApplication.java
MAIN_CLASS=mall-admin/src/main/java/com/macro/mall/MallAdminApplication.java
if ! grep -q "SpringBootServletInitializer" "$MAIN_CLASS"; then
  cat > "$MAIN_CLASS" << 'EOF'
package com.macro.mall;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.builder.SpringApplicationBuilder;
import org.springframework.boot.web.servlet.support.SpringBootServletInitializer;

/**
 * 应用启动入口（WAR 部署用于 Spring4Shell 复现）
 */
@SpringBootApplication
public class MallAdminApplication extends SpringBootServletInitializer {

    @Override
    protected SpringApplicationBuilder configure(SpringApplicationBuilder application) {
        return application.sources(MallAdminApplication.class);
    }

    public static void main(String[] args) {
        SpringApplication.run(MallAdminApplication.class, args);
    }
}
EOF
fi

# 3. Add Greeting DTO and GreetingController (form endpoint for exploit)
GREETING_DTO=mall-admin/src/main/java/com/macro/mall/dto/Greeting.java
GREETING_SRC=mall-admin/src/main/java/com/macro/mall/controller/GreetingController.java
mkdir -p "$(dirname "$GREETING_SRC")" "$(dirname "$GREETING_DTO")"
if [ ! -f "$GREETING_DTO" ]; then
  cat > "$GREETING_DTO" << 'EOF'
package com.macro.mall.dto;

public class Greeting {
    private String name;
    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
}
EOF
fi
if [ ! -f "$GREETING_SRC" ]; then
  cat > "$GREETING_SRC" << 'EOF'
package com.macro.mall.controller;

import com.macro.mall.dto.Greeting;
import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.ModelAttribute;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.ResponseBody;

/**
 * Form controller for Spring4Shell reproduction. Binds request params to POJO.
 */
@Controller
public class GreetingController {

    @GetMapping("/greeting")
    @ResponseBody
    public String greetingForm() {
        return "ok";
    }

    @PostMapping("/greeting")
    @ResponseBody
    public String greetingSubmit(@ModelAttribute Greeting greeting) {
        return "ok";
    }
}
EOF
fi

# 4. Add simple greeting view (optional - exploit works on POST)
# The POC POSTs to /greeting - we just need the endpoint to exist

echo "Patch applied. Run: mvn clean package -pl mall-admin -am -DskipTests"
