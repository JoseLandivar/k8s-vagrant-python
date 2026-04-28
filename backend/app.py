import os
import socket
from uuid import uuid4

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

app = FastAPI(
    title="Tasks API",
    description="API REST de tareas — desplegada en Kubernetes",
    version="1.0.0",
)


class TaskIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=200)
    done: bool = False


class Task(TaskIn):
    id: str


tasks: dict[str, Task] = {}


@app.get("/")
def root():
    return {
        "message": "Tasks API funcionando",
        "pod": socket.gethostname(),
        "version": app.version,
    }


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/tasks", response_model=list[Task])
def list_tasks():
    return list(tasks.values())


@app.post("/tasks", response_model=Task, status_code=201)
def create_task(payload: TaskIn):
    task = Task(id=str(uuid4()), **payload.model_dump())
    tasks[task.id] = task
    return task


@app.get("/tasks/{task_id}", response_model=Task)
def get_task(task_id: str):
    if task_id not in tasks:
        raise HTTPException(status_code=404, detail="Task not found")
    return tasks[task_id]


@app.delete("/tasks/{task_id}", status_code=204)
def delete_task(task_id: str):
    if task_id not in tasks:
        raise HTTPException(status_code=404, detail="Task not found")
    del tasks[task_id]
