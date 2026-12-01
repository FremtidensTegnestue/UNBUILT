#ifndef UNBUILT_MOTOR_H
#define UNBUILT_MOTOR_H

#include <stddef.h>
#include <stdint.h>

typedef struct Motor Motor;
// One open owner per database. All returned strings (including errors) belong to the caller.
Motor *unbuilt_open(const char *path, char **error);
char *unbuilt_command(Motor *motor, const char *request, char **error);
char *unbuilt_capture(Motor *motor, const char *request, const uint8_t *bytes, size_t length, char **error);
void unbuilt_free(char *value);
void unbuilt_close(Motor *motor);

#endif
