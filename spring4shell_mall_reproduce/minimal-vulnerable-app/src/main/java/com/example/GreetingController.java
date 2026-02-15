package com.example;

import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.ModelAttribute;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.ResponseBody;

@Controller
public class GreetingController {

    @PostMapping("/greeting")
    @ResponseBody
    public String greetingSubmit(@ModelAttribute Greeting greeting) {
        return "ok";
    }
}
