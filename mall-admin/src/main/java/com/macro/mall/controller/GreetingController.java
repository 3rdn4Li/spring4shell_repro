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
