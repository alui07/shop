package dev.shop.api.notification;

record ConfirmationEmail(String from, String to, String subject, String text) {}
